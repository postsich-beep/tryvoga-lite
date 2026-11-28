import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/geo/geo_data.dart';
import 'package:chutky/geo/oblast_geo.dart';
import 'package:chutky/location/locator.dart';
import 'package:chutky/news/news_source.dart';
import 'package:chutky/news/telegram_posts.dart';
import 'package:chutky/ui/oblast_map.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;

/// Момент «зараз» у тестах: 24 листопада 2026 року, 17:43:30 UTC.
final testNow = DateTime.utc(2026, 11, 24, 17, 43, 30);

Map<String, dynamic> sourceJson({bool stale = false}) {
  return {
    'name': 'Повітряна тривога (дзеркало siren.pp.ua)',
    'url': 'https://siren.pp.ua',
    'checked_at': '2026-11-24T17:43:28Z',
    'changed_at': null,
    'stale': stale,
  };
}

/// Відповідь сервера: тривог немає.
Map<String, dynamic> quietJson({bool stale = false}) {
  return {
    'region': {'uid': '27', 'title': 'Львівська область'},
    'status': 'none',
    'alert_level': null,
    'alert_types': <String>[],
    'started_at': null,
    'summary': {'threats': <Object>[], 'locations': <String>[], 'notes': <String>[]},
    'alerts': <Object>[],
    'source': sourceJson(stale: stale),
    'disclaimer': null,
  };
}

/// Відповідь сервера: жовтий рівень в одному районі, як у справжніх даних джерела.
Map<String, dynamic> partialJson() {
  return {
    'region': {'uid': '27', 'title': 'Львівська область'},
    'status': 'partial',
    'alert_level': 'yellow',
    'alert_types': ['air_raid'],
    'started_at': '2026-11-24T16:53:38.871019Z',
    'summary': {
      'threats': <Object>[],
      'locations': ['Львівський район'],
      'notes': <String>[],
    },
    'alerts': [
      {
        'location_uid': '90',
        'location_title': 'Львівський район',
        'location_type': 'raion',
        'location_raion': 'Львівський район',
        'alert_type': 'air_raid',
        'alert_level': 'yellow',
        'started_at': '2026-11-24T16:53:38.871019Z',
        'updated_at': '2026-11-24T16:53:38.871019Z',
        'notes': null,
        'threats': <Object>[],
      },
    ],
    'source': sourceJson(),
    'disclaimer': null,
  };
}

/// Відповідь сервера з переліком загроз: формат джерела alerts.in.ua.
Map<String, dynamic> activeWithThreatsJson() {
  return {
    'region': {'uid': '27', 'title': 'Львівська область'},
    'status': 'active',
    'alert_level': 'red',
    'alert_types': ['air_raid'],
    'started_at': '2026-11-24T15:00:00Z',
    'summary': {
      'threats': [
        {
          'threat_type': 'ballistic_missiles',
          'label': 'Балістичні ракети',
          'level': 'red',
          'started_at': '2026-11-24T15:00:00Z',
          'locations': ['Львівська область'],
          'source_messages': ['Загроза балістики'],
        },
      ],
      'locations': ['Львівська область'],
      'notes': ['Примітка джерела'],
    },
    'alerts': [
      {
        'location_uid': '27',
        'location_title': 'Львівська область',
        'location_type': 'oblast',
        'location_raion': null,
        'alert_type': 'air_raid',
        'alert_level': 'red',
        'started_at': '2026-11-24T15:00:00Z',
        'updated_at': '2026-11-24T15:00:05Z',
        'notes': 'Примітка джерела',
        'threats': <Object>[],
      },
    ],
    'source': {
      'name': 'alerts.in.ua',
      'url': 'https://alerts.in.ua',
      'checked_at': '2026-11-24T17:43:28Z',
      'changed_at': '2026-11-24T17:40:00Z',
      'stale': false,
    },
    'disclaimer': 'Застереження джерела',
  };
}

Map<String, dynamic> channelsJson() {
  return {
    'region': {'uid': '27', 'title': 'Львівська область'},
    'channels': [
      {
        'id': 'lvivych_news',
        'title': 'Львівич | Новини',
        'description': 'Новини Львова й області',
        'kind': 'unofficial',
        'scope': 'region',
        'default_enabled': true,
        'url': 'https://t.me/lvivych_news',
        'preview_url': 'https://t.me/s/lvivych_news',
      },
      {
        'id': 'vanek_nikolaev',
        'title': 'Николаевский Ванёк',
        'description': 'Моніторинг повітряних загроз по всій Україні',
        'kind': 'unofficial',
        'scope': 'national',
        'default_enabled': true,
        'url': 'https://t.me/vanek_nikolaev',
        'preview_url': 'https://t.me/s/vanek_nikolaev',
      },
    ],
  };
}

/// Відповідь сервера для карти: Львівщина спокійна, на Київщині жовтий рівень
/// в одному районі, на Донеччині червоний в усій області, про Севастополь даних немає.
Map<String, dynamic> mapJson({bool stale = false}) {
  Map<String, dynamic> oblast(String uid, String title, String? status, String? level) {
    return {
      'uid': uid,
      'title': title,
      'covered': status != null,
      'status': status,
      'alert_level': level,
      'started_at': status == null || status == 'none' ? null : '2026-11-24T16:53:38Z',
    };
  }

  return {
    'oblasts': [
      oblast('27', 'Львівська область', 'none', null),
      oblast('14', 'Київська область', 'partial', 'yellow'),
      oblast('28', 'Донецька область', 'active', 'red'),
      oblast('30', 'м. Севастополь', null, null),
    ],
    'areas': [
      {
        'uid': '74',
        'title': 'Вишгородський район',
        'type': 'raion',
        'oblast_uid': '14',
        'raion': 'Вишгородський район',
        'alert_level': 'yellow',
        'alert_types': ['air_raid'],
        'started_at': '2026-11-24T16:53:38Z',
      },
      {
        'uid': '28',
        'title': 'Донецька область',
        'type': 'oblast',
        'oblast_uid': '28',
        'raion': null,
        'alert_level': 'red',
        'alert_types': ['air_raid'],
        'started_at': '2026-11-24T05:11:10Z',
      },
    ],
    'source': sourceJson(stale: stale),
    'disclaimer': null,
  };
}

/// Тестова карта Львівської області: два райони по дві громади.
/// Остання громада без ідентифікатора: джерело тривог такої не знає.
Map<String, dynamic> oblastGeoJson() {
  return {
    'attribution': '© тестові дані',
    'oblast': '27',
    'bounds': [22.0, 48.0, 26.0, 50.0],
    'raions': [
      {
        'uid': '90',
        'title': 'Львівський район',
        'label': [23.0, 49.0],
        'rings': [_square(22, 48, 24, 50)],
      },
      {
        'uid': '91',
        'title': 'Дрогобицький район',
        'label': [25.0, 49.0],
        'rings': [_square(24, 48, 26, 50)],
      },
    ],
    'hromadas': [
      {
        'uid': '833',
        'raion': 0,
        'title': 'Бібрська міська громада',
        'rings': [_square(22, 48, 24, 49)],
      },
      {
        'uid': '845',
        'raion': 0,
        'title': 'Львівська міська громада',
        'rings': [_square(22, 49, 24, 50)],
      },
      {
        'uid': '867',
        'raion': 1,
        'title': 'Бориславська міська громада',
        'rings': [_square(24, 48, 26, 49)],
      },
      {
        'uid': null,
        'raion': 1,
        'title': 'Східницька селищна громада',
        'rings': [_square(24, 49, 26, 50)],
      },
    ],
  };
}

OblastGeo testOblastGeo() => OblastGeo.fromJson(oblastGeoJson());

/// Завантажувач карти області для тестів: карта готова одразу.
Future<OblastGeo> loadTestOblastGeo(String oblastUid) => SynchronousFuture(testOblastGeo());

/// Тривога в локації, як її віддає сервер.
Map<String, dynamic> alertJson({
  required String? uid,
  required String title,
  required String type,
  String? level = 'red',
}) {
  return {
    'location_uid': uid,
    'location_title': title,
    'location_type': type,
    'location_raion': null,
    'alert_type': 'air_raid',
    'alert_level': level,
    'started_at': '2026-11-24T16:53:38Z',
    'updated_at': '2026-11-24T16:53:38Z',
    'notes': null,
    'threats': <Object>[],
  };
}

List<double> _square(double west, double south, double east, double north) {
  return [west, south, east, south, east, north, west, north, west, south];
}

/// Умовна карта з прямокутників: Львівщина ліворуч і в центрі, Київщина праворуч.
/// Центр карти потрапляє у Львівську область.
GeoData testGeo() {
  return GeoData.fromJson({
    'attribution': '© тестові дані',
    'bounds': [22.0, 48.0, 32.0, 51.0],
    'oblasts': [
      {
        'uid': '27',
        'oblast': '27',
        'title': 'Львівська область',
        'label': [26.0, 49.5],
        'rings': [_square(22, 48, 30, 51)],
      },
      {
        'uid': '14',
        'oblast': '14',
        'title': 'Київська область',
        'label': [31.0, 49.5],
        'rings': [_square(30, 48, 32, 51)],
      },
    ],
    'raions': [
      {
        'uid': '90',
        'oblast': '27',
        'title': 'Львівський район',
        'label': [24.0, 49.5],
        'rings': [_square(22, 48, 26, 51)],
      },
      {
        'uid': '91',
        'oblast': '27',
        'title': 'Дрогобицький район',
        'label': [28.0, 49.5],
        'rings': [_square(26, 48, 30, 51)],
      },
      {
        'uid': '74',
        'oblast': '14',
        'title': 'Вишгородський район',
        'label': [31.0, 49.5],
        'rings': [_square(30, 48, 32, 51)],
      },
    ],
  });
}

/// Сервер у тестах: віддає заготовлений статус або помилку.
/// Геолокація для тестів: повертає задану відповідь і запам'ятовує звернення.
class FakeLocator implements Locator {
  FakeLocator(this.result);

  LocateResult result;
  int calls = 0;
  final List<LocateFailure> settingsOpened = [];

  @override
  Future<LocateResult> locate() async {
    calls++;
    return result;
  }

  @override
  Future<void> openSettings(LocateFailure failure) async {
    settingsOpened.add(failure);
  }
}

class FakeApi implements RegionApi {
  FakeApi({
    this.status,
    this.error,
    this.channels = const [],
    this.places,
    this.map,
    this.mapError,
  });

  RegionStatus? status;
  ApiException? error;
  List<Channel> channels;

  /// База міст. null — сервер старий і бази не має.
  RegionPlaces? places;
  int placesCalls = 0;
  MapStatus? map;
  ApiException? mapError;
  int regionCalls = 0;
  int mapCalls = 0;
  final List<String> regionUids = [];

  @override
  Future<MapStatus> fetchMap() async {
    mapCalls++;
    final error = mapError;
    if (error != null) {
      throw error;
    }
    return map!;
  }

  @override
  Future<RegionStatus> fetchRegion(String uid) async {
    regionCalls++;
    regionUids.add(uid);
    final error = this.error;
    if (error != null) {
      throw error;
    }
    return status!;
  }

  @override
  Future<List<Channel>> fetchChannels(String uid) async => channels;

  @override
  Future<RegionPlaces> fetchPlaces(String uid) async {
    placesCalls++;
    final places = this.places;
    if (places == null) {
      throw const ApiException(ApiErrorKind.server);
    }
    return places;
  }
}

Map<String, dynamic> channelJson(
  String id, {
  String kind = 'unofficial',
  String scope = 'place',
  String category = 'news',
  int? subscribers,
  String? title,
}) {
  return {
    'id': id,
    'title': title ?? 'Канал $id',
    'description': '',
    'kind': kind,
    'scope': scope,
    'default_enabled': true,
    'url': 'https://t.me/$id',
    'preview_url': 'https://t.me/s/$id',
    'category': category,
    'subscribers': subscribers,
    'media_id': null,
    'language': 'uk',
    'score': 50,
  };
}

/// Відповідь сервера з базою міст Львівщини: обласний центр і два міста.
Map<String, dynamic> placesJson() {
  return {
    'region': {'uid': '27', 'title': 'Львівська область'},
    'checked_at': '2026-11-25',
    'oblast': {
      'channels': [
        channelJson('lvivskaODA', kind: 'official', scope: 'region', category: 'official',
            title: 'Львівська ОВА'),
        channelJson('lvivych_news', scope: 'region', subscribers: 464000, title: 'Львівич'),
      ],
      'links': [
        {'title': 'Суспільне Львів', 'kind': 'public_broadcaster', 'url': 'https://suspilne.media/lviv/'},
      ],
    },
    'places': [
      {
        'id': 'lviv',
        'name': 'Львів',
        'kind': 'oblast_center',
        'raion': 'Львівський район',
        'raion_uid': '90',
        'hromada_uid': '845',
        'occupied': false,
        'channels': [
          channelJson('lviv_city', kind: 'official', category: 'official', title: 'Львівська міська рада'),
          channelJson('lvivtp', subscribers: 243000, title: 'Типовий Львів'),
        ],
        'links': [
          {'title': 'Львівська міська рада', 'kind': 'council_site', 'url': 'https://city-adm.lviv.ua/'},
        ],
      },
      {
        'id': 'boryslav',
        'name': 'Борислав',
        'kind': 'city',
        'raion': 'Дрогобицький район',
        'raion_uid': '91',
        'hromada_uid': '867',
        'occupied': false,
        'channels': [channelJson('boryslav_news', subscribers: 12000, title: 'Борислав новини')],
        'links': <Object>[],
      },
      {
        'id': 'skhidnytsia',
        'name': 'Східниця',
        'kind': 'city',
        'raion': 'Дрогобицький район',
        'raion_uid': '91',
        'hromada_uid': null,
        'occupied': false,
        'channels': <Object>[],
        'links': <Object>[],
      },
    ],
    'national': [
      channelJson('vanek_nikolaev', scope: 'national', category: 'monitoring',
          subscribers: 2560000, title: 'Николаевский Ванёк'),
    ],
    'note': 'Неофіційні канали — це те, що «кажуть».',
  };
}


/// Точка на екрані посередині громади на видимій карті області (тестова карта).
Offset hromadaCenter(WidgetTester tester, String title) {
  final map = find.byType(OblastMap).first;
  final geo = testOblastGeo();
  final ring = geo.hromadas.firstWhere((h) => h.title == title).rings.first;
  final lat = ring.map((p) => p.latitude).reduce((a, b) => a + b) / ring.length;
  final lon = ring.map((p) => p.longitude).reduce((a, b) => a + b) / ring.length;
  final projection = OblastProjection.fit(geo, tester.getSize(map));
  return tester.getTopLeft(map) + projection.point(LatLng(lat, lon));
}


/// Топ новин без Telegram: заздалегідь задані дописи.
class FakeNews implements NewsSource {
  FakeNews([this.posts = const []]);

  final List<TelegramPost> posts;

  /// Жоден канал «не відповідає».
  bool fail = false;

  int calls = 0;
  final forced = <bool>[];

  /// Періоди, за які просили найобговорюваніше: (від, до).
  final periods = <(DateTime, DateTime)>[];

  @override
  Future<NewsDigest> latest(List<Channel> channels, {bool force = false}) async {
    calls++;
    forced.add(force);
    return NewsDigest(
      posts: fail ? const [] : posts,
      channels: channels.length,
      failed: fail ? channels : const [],
      loadedAt: testNow,
    );
  }

  @override
  Future<NewsDigest> period(
    List<Channel> channels, {
    required DateTime from,
    required DateTime to,
    int maxPages = 5,
    bool force = false,
  }) async {
    calls++;
    forced.add(force);
    periods.add((from, to));
    return NewsDigest(
      posts: fail ? const [] : posts,
      channels: channels.length,
      failed: fail ? channels : const [],
      loadedAt: testNow,
      scores: {for (final p in posts) p.id: 1.5},
    );
  }
}

/// Допис каналу для топу новин.
TelegramPost newsPost(
  String channelId,
  String number,
  String text, {
  String? title,
  Duration ago = Duration.zero,
  bool hasPhoto = false,
  int? views,
  int reactions = 0,
}) {
  return TelegramPost(
    channel: Channel.fromJson(channelJson(channelId, scope: 'region', title: title ?? channelId)),
    id: '$channelId/$number',
    date: testNow.subtract(ago),
    text: text,
    url: 'https://t.me/$channelId/$number',
    hasPhoto: hasPhoto,
    views: views,
    reactions: reactions,
  );
}
