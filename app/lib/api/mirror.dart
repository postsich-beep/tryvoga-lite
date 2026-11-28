import 'dart:convert';

import 'package:http/http.dart' as http;

import 'client.dart';
import 'models.dart';

/// Запасний шлях до даних про тривоги: застосунок сам читає відкрите дзеркало
/// API «Повітряна тривога» (siren.pp.ua) — те саме джерело, яке опитує сервер.
///
/// Навіщо: безкоштовний сервер на Render засинає й прокидається до хвилини.
/// Поки він прокидається, карта не мусить бути порожньою. Розбір повторює сервер
/// рядок у рядок (backend/tryvoga_backend/ukrainealarm.py і store.py), а тест
/// mirror_contract_test звіряє результат із відповідями самого сервера на ті самі знімки.
class MirrorApi {
  MirrorApi({
    required this.baseUrl,
    required Future<MirrorTree> Function() tree,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 8),
    DateTime Function()? clock,
    this.reuseFor = const Duration(seconds: 3),
  }) : _loadTree = tree,
       _http = httpClient ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final String baseUrl;
  final Duration timeout;

  /// Карта й екран області, відкриті майже одночасно, беруть один знімок.
  final Duration reuseFor;
  final Future<MirrorTree> Function() _loadTree;
  final http.Client _http;
  final DateTime Function() _clock;

  Future<MirrorTree>? _tree;
  Future<MirrorSnapshot>? _pending;
  MirrorSnapshot? _last;

  static const sourceName = 'Повітряна тривога (дзеркало siren.pp.ua)';
  static const sourceUrl = 'https://siren.pp.ua';

  Future<MapStatus> fetchMap() async {
    final snapshot = await _snapshot();
    return MapStatus.fromJson(snapshot.mapJson());
  }

  Future<RegionStatus> fetchRegion(String uid) async {
    final snapshot = await _snapshot();
    return RegionStatus.fromJson(snapshot.regionJson(uid));
  }

  Future<MirrorSnapshot> _snapshot() {
    final last = _last;
    if (last != null && _clock().difference(last.checkedAt) < reuseFor) {
      return Future.value(last);
    }
    return _pending ??= _load().whenComplete(() => _pending = null);
  }

  /// ETag останньої відповіді: дзеркало відповідає 304 без тіла, якщо нічого
  /// не змінилося (перевірено 28.11) — 0 байт замість 24 КБ.
  String? _etag;

  Future<MirrorSnapshot> _load() async {
    // Запит іде в мережу одразу, дерево регіонів розбирається тим часом.
    final last = _last;
    final etag = last == null ? null : _etag;
    // Помилка мережі перетворюється на null одразу, щоб не лишитися без обробника,
    // поки розбирається дерево.
    final request = _http
        .get(
          Uri.parse('$baseUrl/alerts'),
          headers: {'Accept': 'application/json', 'If-None-Match': ?etag},
        )
        .timeout(timeout)
        .then<http.Response?>((response) => response, onError: (Object _) => null);
    final tree = await (_tree ??= _loadTree().catchError((Object error) {
      _tree = null;
      throw error;
    }));
    final response = await request;
    if (response == null) {
      throw const ApiException(ApiErrorKind.offline);
    }
    if (response.statusCode == 304 && last != null) {
      final confirmed = last.confirmed(_clock().toUtc());
      _last = confirmed;
      return confirmed;
    }
    if (response.statusCode != 200) {
      throw const ApiException(ApiErrorKind.server);
    }
    // ETag запам'ятовується лише разом зі знімком, який вдалося розібрати. Інакше
    // наступна відповідь 304 «підтвердила» б старий знімок як свіжий (консиліум, O-01).
    _etag = null;
    final Object? payload;
    try {
      payload = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final snapshot = MirrorSnapshot.parse(payload, tree, checkedAt: _clock().toUtc());
    _last = snapshot;
    _etag = response.headers['etag'];
    return snapshot;
  }

  void close() => _http.close();
}

/// Регіон із дерева API, прив'язаний до області з переліку сервера.
class MirrorRegion {
  const MirrorRegion({
    required this.uid,
    required this.title,
    required this.kind,
    required this.oblastUid,
    required this.oblastTitle,
    required this.raion,
  });

  final String uid;
  final String? title;
  final String kind;
  final String? oblastUid;
  final String? oblastTitle;
  final String? raion;
}

/// Стисле дерево регіонів (assets/alerts/regions.json, tools/alerts/build_app_data.py).
class MirrorTree {
  MirrorTree._(this.oblasts, this._regions, this._ignored) {
    final covered = {
      for (final r in _regions.values)
        if (r.oblastUid != null && r.oblastUid == r.uid) r.uid,
    };
    uncovered = {for (final uid in oblasts.keys) if (!covered.contains(uid)) uid};
    final byOblast = <String, Set<String>>{};
    for (final r in _regions.values) {
      final oblast = r.oblastUid;
      if (r.kind == 'raion' && oblast != null) {
        (byOblast[oblast] ??= <String>{}).add(r.uid);
      }
    }
    districts = byOblast;
    oblastByTitle = {for (final e in oblasts.entries) e.value: e.key};
  }

  factory MirrorTree.fromJson(Object? data) {
    if (data is! Map<String, dynamic>) {
      throw const FormatException('дерево регіонів не є об\'єктом');
    }
    final oblasts = <String, String>{
      for (final pair in data['oblasts'] as List<dynamic>)
        (pair as List<dynamic>)[0] as String: pair[1] as String,
    };
    final regions = <String, MirrorRegion>{};
    for (final entry in (data['regions'] as Map<String, dynamic>).entries) {
      final row = entry.value as List<dynamic>;
      final oblastUid = row[3] as String?;
      regions[entry.key] = MirrorRegion(
        uid: row[0] as String,
        title: row[1] as String?,
        kind: row[2] as String,
        oblastUid: oblastUid,
        oblastTitle: oblastUid == null ? null : oblasts[oblastUid],
        raion: row[4] as String?,
      );
    }
    return MirrorTree._(oblasts, regions, {
      for (final id in data['ignored'] as List<dynamic>) id as String,
    });
  }

  /// Області в порядку сервера: uid → назва.
  final Map<String, String> oblasts;
  final Map<String, MirrorRegion> _regions;
  final Set<String> _ignored;

  /// Області, яких немає в дереві: про них джерело даних не має.
  late final Set<String> uncovered;

  /// Райони кожної області.
  late final Map<String, Set<String>> districts;
  late final Map<String, String> oblastByTitle;

  MirrorRegion? operator [](String id) => _regions[id];

  bool isIgnored(String id) => _ignored.contains(id);
}

/// Тривога в тому вигляді, в якому її зберігає сервер.
class _Alert {
  const _Alert({
    required this.locationUid,
    required this.locationTitle,
    required this.locationType,
    required this.locationOblast,
    required this.locationOblastUid,
    required this.locationRaion,
    required this.alertType,
    required this.alertLevel,
    required this.startedAt,
    required this.updatedAt,
    required this.notes,
  });

  final String? locationUid;
  final String? locationTitle;
  final String locationType;
  final String? locationOblast;
  final String? locationOblastUid;
  final String? locationRaion;
  final String alertType;
  final String? alertLevel;
  final DateTime? startedAt;
  final DateTime? updatedAt;
  final String? notes;

  bool belongsTo(String uid, String title) {
    if (locationUid == uid || locationOblastUid == uid) {
      return true;
    }
    return locationOblastUid == null && locationOblast == title;
  }

  bool coversWhole(String uid) => locationUid == uid;

  Map<String, dynamic> toJson() => {
    'location_uid': locationUid,
    'location_title': locationTitle,
    'location_type': locationType,
    'location_raion': locationRaion,
    'alert_type': alertType,
    'alert_level': alertLevel,
    'started_at': _time(startedAt),
    'updated_at': _time(updatedAt),
    'notes': safeText(notes),
    'threats': const <Object>[],
  };
}

// Тестовий регіон «0», Крим (9999 → 29) і міста Запоріжжя й Харків у складі своїх
// областей уже враховано в дереві (tools/alerts/build_app_data.py, код сервера).
const _locationKinds = {'State': 'oblast', 'District': 'raion', 'Community': 'hromada'};
const _alertTypes = {
  'AIR': 'air_raid',
  'ARTILLERY': 'artillery_shelling',
  'URBAN_FIGHTS': 'urban_fights',
  'CHEMICAL': 'chemical',
  'NUCLEAR': 'nuclear',
};
const _levelRank = {'red': 2, 'yellow': 1};

/// Знімок дзеркала, розібраний так само, як на сервері.
class MirrorSnapshot {
  MirrorSnapshot._(this._tree, this._alerts, this.checkedAt);

  /// Неочікуваний формат — помилка, а не «тривог немає»: інакше збій джерела
  /// виглядав би як відбій.
  ///
  /// [strictRegions]: регіон, якого немає у вбудованому дереві (дерево застаріло разом
  /// із застосунком), робить відповідь помилкою. Сервер у такому разі перечитує дерево,
  /// застосунок — не може; без цього тривога в новому регіоні не потрапила б у жодну
  /// область, і область показала б «тривог немає» (консиліум, 12-opponent §8.1).
  /// Вимикається лише в контрактному тесті, щоб звірити решту розбору з сервером.
  factory MirrorSnapshot.parse(
    Object? payload,
    MirrorTree tree, {
    required DateTime checkedAt,
    bool strictRegions = true,
  }) {
    if (payload is! List<dynamic>) {
      throw const ApiException(ApiErrorKind.badResponse);
    }
    final alerts = <_Alert>[];
    final seen = <String>{};
    for (final record in payload) {
      if (record is! Map<String, dynamic> || record['activeAlerts'] is! List<dynamic>) {
        throw const ApiException(ApiErrorKind.badResponse);
      }
      final recordId = _str(record['regionId']);
      for (final item in record['activeAlerts'] as List<dynamic>) {
        if (item is! Map<String, dynamic>) {
          throw const ApiException(ApiErrorKind.badResponse);
        }
        final regionId = _str(item['regionId']) ?? recordId;
        if (regionId == null) {
          throw const ApiException(ApiErrorKind.badResponse);
        }
        final rawType = (_str(item['type']) ?? '').toUpperCase();
        // Запис громади повторює тривогу району: тривога — це пара «регіон, тип».
        if (!seen.add('$regionId\u0000$rawType') || tree.isIgnored(regionId)) {
          continue;
        }
        final known = tree[regionId];
        if (known == null && strictRegions) {
          throw const ApiException(ApiErrorKind.badResponse);
        }
        final region =
            known ??
            // Регіону немає в дереві: область невідома, тож тривога до неї не потрапить.
            MirrorRegion(
              uid: regionId,
              title: regionId == recordId ? _str(record['regionName']) : null,
              kind: _locationKinds[_str(item['regionType']) ?? ''] ?? 'unknown',
              oblastUid: null,
              oblastTitle: null,
              raion: null,
            );
        final rawLevels = item['activeAlertLevels'];
        final levels = rawLevels is List<dynamic>
            ? rawLevels.whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        final updatedAt = _parseTime(item['lastUpdate']);
        final moments = [updatedAt, for (final l in levels) _parseTime(l['createdAt'])]
            .whereType<DateTime>()
            .toList();
        final reasons = <String>[];
        for (final level in levels) {
          final reason = _str(level['reason']);
          if (reason != null && !reasons.contains(reason)) {
            reasons.add(reason);
          }
        }
        alerts.add(
          _Alert(
            locationUid: region.uid,
            locationTitle: region.title,
            locationType: region.kind,
            locationOblast: region.oblastTitle,
            locationOblastUid: region.oblastUid,
            locationRaion: region.raion,
            alertType: _alertTypes[rawType] ?? 'unknown',
            alertLevel: _highest([
              for (final l in levels) _str(l['alertLevel'])?.toLowerCase(),
            ]),
            startedAt: moments.isEmpty ? null : moments.reduce(_earlier),
            updatedAt: updatedAt,
            notes: reasons.isEmpty ? null : reasons.join('; '),
          ),
        );
      }
    }
    return MirrorSnapshot._(tree, alerts, checkedAt);
  }

  final MirrorTree _tree;
  final List<_Alert> _alerts;
  final DateTime checkedAt;

  /// Той самий знімок, підтверджений джерелом знову (відповідь 304) у мить [at].
  MirrorSnapshot confirmed(DateTime at) => MirrorSnapshot._(_tree, _alerts, at);

  Map<String, dynamic> get _source => {
    'name': MirrorApi.sourceName,
    'url': MirrorApi.sourceUrl,
    'checked_at': _time(checkedAt),
    'changed_at': null,
    'stale': false,
  };

  /// Те саме, що відповідає сервер на /v1/map.
  Map<String, dynamic> mapJson() {
    final oblasts = <Map<String, dynamic>>[];
    for (final MapEntry(key: uid, value: title) in _tree.oblasts.entries) {
      if (_tree.uncovered.contains(uid)) {
        // Про регіон немає даних: «тривог немає» тут було б вигадкою.
        oblasts.add({
          'uid': uid,
          'title': title,
          'covered': false,
          'status': null,
          'alert_level': null,
          'started_at': null,
        });
        continue;
      }
      final view = _view(uid, title);
      oblasts.add({
        'uid': uid,
        'title': title,
        'covered': true,
        'status': view.status,
        'alert_level': _highest(view.defining.map((a) => a.alertLevel)),
        'started_at': _time(view.startedAt),
      });
    }

    final byLocation = <String, List<_Alert>>{};
    final oblastOf = <String, String>{};
    for (final alert in _alerts) {
      final oblastUid = _oblastUid(alert);
      final uid = alert.locationUid;
      if (uid == null || oblastUid == null) {
        continue;
      }
      (byLocation[uid] ??= []).add(alert);
      oblastOf[uid] = oblastUid;
    }
    final areas = [
      for (final MapEntry(key: uid, value: items) in byLocation.entries)
        {
          'uid': uid,
          'title': items.first.locationTitle,
          'type': items.first.locationType,
          'oblast_uid': oblastOf[uid],
          'raion': items.first.locationRaion,
          'alert_level': _highest(items.map((a) => a.alertLevel)),
          'alert_types': _types(items),
          'started_at': _time(_earliest(items)),
        },
    ];
    return {'oblasts': oblasts, 'areas': areas, 'source': _source, 'disclaimer': null};
  }

  /// Те саме, що відповідає сервер на `/v1/regions/{uid}`.
  Map<String, dynamic> regionJson(String uid) {
    final title = _tree.oblasts[uid];
    if (title == null) {
      throw const ApiException(ApiErrorKind.server);
    }
    if (_tree.uncovered.contains(uid)) {
      throw const ApiException(ApiErrorKind.notCovered);
    }
    final view = _view(uid, title);
    return {
      'region': {'uid': uid, 'title': title},
      'status': view.status,
      'alert_level': _highest(view.defining.map((a) => a.alertLevel)),
      'alert_types': _types(view.inRegion),
      'started_at': _time(view.startedAt),
      'summary': _summary(view.inRegion),
      'alerts': [for (final a in view.inRegion) a.toJson()],
      'source': _source,
      'disclaimer': null,
    };
  }

  String? _oblastUid(_Alert alert) {
    final oblasts = _tree.oblasts;
    if (oblasts.containsKey(alert.locationOblastUid)) {
      return alert.locationOblastUid;
    }
    if (oblasts.containsKey(alert.locationUid)) {
      return alert.locationUid;
    }
    final oblastTitle = alert.locationOblast;
    if (alert.locationOblastUid == null && oblastTitle != null) {
      return _tree.oblastByTitle[oblastTitle];
    }
    return null;
  }

  _View _view(String uid, String title) {
    final inRegion = [for (final a in _alerts) if (a.belongsTo(uid, title)) a];
    final whole = [for (final a in inRegion) if (a.coversWhole(uid)) a];
    final districts = _tree.districts[uid] ?? const <String>{};
    final byDistrict = [for (final a in inRegion) if (districts.contains(a.locationUid)) a];

    if (whole.isNotEmpty) {
      return _View('active', whole, inRegion, _earliest(whole));
    }
    final covered = {for (final a in byDistrict) a.locationUid};
    if (districts.isNotEmpty &&
        covered.length == districts.length &&
        covered.containsAll(districts)) {
      // Окремої тривоги на всю область немає, але тривога є в кожному районі.
      return _View('active', byDistrict, inRegion, _coveredSince(byDistrict));
    }
    if (inRegion.isNotEmpty) {
      return _View('partial', inRegion, inRegion, _earliest(inRegion));
    }
    return _View('none', const [], inRegion, null);
  }

  static Map<String, dynamic> _summary(List<_Alert> alerts) {
    final locations = <String>[];
    final notes = <String>[];
    for (final alert in alerts) {
      final title = alert.locationTitle;
      if (title != null && title.isNotEmpty && !locations.contains(title)) {
        locations.add(title);
      }
      final note = safeText(alert.notes);
      if (note != null && !notes.contains(note)) {
        notes.add(note);
      }
    }
    // Загроз дзеркало не передає: їх має лише API alerts.in.ua.
    return {'threats': const <Object>[], 'locations': locations, 'notes': notes};
  }

  static List<String> _types(List<_Alert> alerts) =>
      ({for (final a in alerts) a.alertType}.toList()..sort());

  static DateTime? _earliest(List<_Alert> alerts) {
    final started = alerts.map((a) => a.startedAt).whereType<DateTime>();
    return started.isEmpty ? null : started.reduce(_earlier);
  }

  /// Відколи тривога є в кожному районі: момент, коли приєднався останній район.
  static DateTime? _coveredSince(List<_Alert> alerts) {
    final first = <String?, DateTime>{};
    for (final alert in alerts) {
      final started = alert.startedAt;
      if (started == null) {
        continue;
      }
      final known = first[alert.locationUid];
      if (known == null || started.isBefore(known)) {
        first[alert.locationUid] = started;
      }
    }
    if (alerts.any((a) => !first.containsKey(a.locationUid))) {
      return null;
    }
    return first.isEmpty ? null : first.values.reduce((a, b) => a.isAfter(b) ? a : b);
  }
}

class _View {
  const _View(this.status, this.defining, this.inRegion, this.startedAt);

  final String status;
  final List<_Alert> defining;
  final List<_Alert> inRegion;
  final DateTime? startedAt;
}

/// Найвищий рівень: червоний вище жовтого. Невідомий рівень лишається, якщо іншого немає.
String? _highest(Iterable<String?> levels) {
  String? best;
  for (final level in levels) {
    if (level == null || level.isEmpty) {
      continue;
    }
    if (best == null || (_levelRank[level] ?? 0) > (_levelRank[best] ?? 0)) {
      best = level;
    }
  }
  return best;
}

final _sensitive = RegExp(
  r'(?<![\p{L}\p{N}_])ппо(?![\p{L}\p{N}_])|протиповітрян',
  caseSensitive: false,
  unicode: true,
);

/// Текст джерела, якщо в ньому немає згадок про роботу ППО (правило docs/legal.md).
String? safeText(String? text) {
  if (text == null || text.isEmpty || _sensitive.hasMatch(text)) {
    return null;
  }
  return text;
}

String? _str(Object? value) {
  if (value == null || value is bool) {
    return null;
  }
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

DateTime? _parseTime(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    return null;
  }
  final parsed = DateTime.tryParse(value.trim());
  if (parsed == null) {
    return null;
  }
  // Час без поясу вважається UTC, як на сервері.
  return parsed.isUtc
      ? parsed
      : (_hasZone(value)
            ? parsed.toUtc()
            : DateTime.utc(
                parsed.year,
                parsed.month,
                parsed.day,
                parsed.hour,
                parsed.minute,
                parsed.second,
                parsed.millisecond,
                parsed.microsecond,
              ));
}

bool _hasZone(String value) => RegExp(r'([zZ]|[+-]\d\d:?\d\d)$').hasMatch(value.trim());

DateTime _earlier(DateTime a, DateTime b) => b.isBefore(a) ? b : a;

String? _time(DateTime? time) => time?.toUtc().toIso8601String();
