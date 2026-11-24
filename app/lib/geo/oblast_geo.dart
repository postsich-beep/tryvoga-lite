import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

/// Район на карті області: контур і точка підпису.
class OblastRaion {
  const OblastRaion({
    required this.uid,
    required this.title,
    required this.label,
    required this.rings,
  });

  /// Ідентифікатор району на сервері. null, якщо джерело тривог такого району не знає.
  final String? uid;
  final String title;

  /// Точка для підпису.
  final LatLng label;

  /// Зовнішні контури району.
  final List<List<LatLng>> rings;

  /// Коротка назва для підпису: без слова «район».
  String get shortTitle => title.replaceFirst(' район', '');
}

/// Суцільна частина громади: зовнішній контур і вирізи в ньому.
typedef HromadaPart = ({List<LatLng> outer, List<List<LatLng>> holes});

/// Громада на карті області.
class Hromada {
  const Hromada({
    required this.uid,
    required this.raionUid,
    required this.title,
    required this.rings,
    this.holes = const {},
  });

  /// Ідентифікатор громади на сервері. null, якщо пари в джерелі тривог не знайшлося:
  /// така громада зафарбовується лише за тривогою в районі чи області.
  final String? uid;

  /// Район, до якого належить громада.
  final String? raionUid;
  final String title;

  /// Усі контури громади, зовнішні й внутрішні. Фігура зафарбовується за правилом
  /// парності: громада всередині іншої громади лишається видимою.
  final List<List<LatLng>> rings;

  /// Номери внутрішніх контурів у [rings]. Внутрішній контур іде одразу за своїм
  /// зовнішнім: це місце, де всередині громади лежить інша громада.
  final Set<int> holes;

  /// Частини громади для карти країни: кожен зовнішній контур зі своїми вирізами.
  List<HromadaPart> get parts {
    final parts = <HromadaPart>[];
    for (var i = 0; i < rings.length; i++) {
      if (holes.contains(i) && parts.isNotEmpty) {
        parts.last.holes.add(rings[i]);
      } else {
        parts.add((outer: rings[i], holes: <List<LatLng>>[]));
      }
    }
    return parts;
  }

  /// Чи лежить точка в громаді. Те саме правило парності: точка у внутрішньому
  /// контурі належить іншій громаді.
  bool contains(LatLng point) {
    var inside = false;
    for (final ring in rings) {
      for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
        final a = ring[i];
        final b = ring[j];
        if ((a.latitude > point.latitude) != (b.latitude > point.latitude)) {
          final x =
              (b.longitude - a.longitude) *
                  (point.latitude - a.latitude) /
                  (b.latitude - a.latitude) +
              a.longitude;
          if (point.longitude < x) {
            inside = !inside;
          }
        }
      }
    }
    return inside;
  }
}

typedef OblastGeoLoader = Future<OblastGeo> Function(String oblastUid);

/// Межі районів і громад однієї області. Дані © учасники OpenStreetMap (ODbL).
class OblastGeo {
  const OblastGeo({
    required this.oblastUid,
    required this.raions,
    required this.hromadas,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  factory OblastGeo.fromJson(Object? data) {
    if (data is! Map<String, dynamic>) {
      throw const FormatException('карта області: очікувався об\'єкт');
    }
    final oblast = data['oblast'];
    if (oblast is! String) {
      throw const FormatException('oblast: очікувався рядок');
    }
    final bounds = _numbers(data['bounds'], 'bounds');
    if (bounds.length != 4) {
      throw const FormatException('bounds: очікувалося чотири числа');
    }
    final raions = [
      for (final item in _list(data['raions'], 'raions')) _raion(item),
    ];
    return OblastGeo(
      oblastUid: oblast,
      raions: raions,
      hromadas: [
        for (final item in _list(data['hromadas'], 'hromadas')) _hromada(item, raions),
      ],
      west: bounds[0],
      south: bounds[1],
      east: bounds[2],
      north: bounds[3],
    );
  }

  static String assetPath(String oblastUid) => 'assets/geo/hromadas/$oblastUid.json';

  /// Завантажує карту області з ресурсів застосунку. Для регіону без такої карти
  /// (м. Київ, Крим, м. Севастополь) завершується помилкою.
  static Future<OblastGeo> load(String oblastUid) async {
    return OblastGeo.fromJson(jsonDecode(await rootBundle.loadString(assetPath(oblastUid))));
  }

  final String oblastUid;
  final List<OblastRaion> raions;
  final List<Hromada> hromadas;

  /// Громада за ідентифікатором джерела тривог або null, якщо такої на карті немає.
  Hromada? hromadaByUid(String uid) {
    for (final hromada in hromadas) {
      if (hromada.uid == uid) {
        return hromada;
      }
    }
    return null;
  }

  /// Громада, у яку потрапляє точка, або null, якщо точка поза областю.
  Hromada? hromadaAt(LatLng point) {
    for (final hromada in hromadas) {
      if (hromada.contains(point)) {
        return hromada;
      }
    }
    return null;
  }

  final double south;
  final double west;
  final double north;
  final double east;

  static List<Object?> _list(Object? value, String what) {
    if (value is! List<Object?>) {
      throw FormatException('$what: очікувався список');
    }
    return value;
  }

  static List<double> _numbers(Object? value, String what) {
    return [
      for (final item in _list(value, what))
        if (item is num) item.toDouble() else throw FormatException('$what: очікувалося число'),
    ];
  }

  static List<List<LatLng>> _rings(Object? value) {
    final rings = <List<LatLng>>[];
    for (final rawRing in _list(value, 'rings')) {
      final flat = _numbers(rawRing, 'rings');
      if (flat.length < 6 || flat.length.isOdd) {
        throw const FormatException('rings: неочікувана довжина контуру');
      }
      rings.add([
        for (var i = 0; i < flat.length; i += 2) LatLng(flat[i + 1], flat[i]),
      ]);
    }
    return rings;
  }

  static OblastRaion _raion(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('raions: очікувався об\'єкт');
    }
    final uid = value['uid'];
    final title = value['title'];
    if ((uid != null && uid is! String) || title is! String) {
      throw const FormatException('raions: неочікуваний формат району');
    }
    final label = _numbers(value['label'], 'label');
    if (label.length != 2) {
      throw const FormatException('label: очікувалося два числа');
    }
    return OblastRaion(
      uid: uid as String?,
      title: title,
      label: LatLng(label[1], label[0]),
      rings: _rings(value['rings']),
    );
  }

  static Hromada _hromada(Object? value, List<OblastRaion> raions) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('hromadas: очікувався об\'єкт');
    }
    final uid = value['uid'];
    final title = value['title'];
    final raion = value['raion'];
    if ((uid != null && uid is! String) ||
        title is! String ||
        raion is! int ||
        raion < 0 ||
        raion >= raions.length) {
      throw const FormatException('hromadas: неочікуваний формат громади');
    }
    final rings = _rings(value['rings']);
    final holes = <int>{};
    if (value['holes'] != null) {
      for (final item in _list(value['holes'], 'holes')) {
        // Перший контур завжди зовнішній.
        if (item is! int || item <= 0 || item >= rings.length) {
          throw const FormatException('holes: неочікуваний номер контуру');
        }
        holes.add(item);
      }
    }
    return Hromada(
      uid: uid as String?,
      raionUid: raions[raion].uid,
      title: title,
      rings: rings,
      holes: holes,
    );
  }
}
