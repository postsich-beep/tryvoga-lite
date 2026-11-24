import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';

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
        'id': 'dczloda',
        'title': 'Оповіщення ЦЗ',
        'description': 'Департамент цивільного захисту Львівської ОВА',
        'kind': 'official',
        'scope': 'region',
        'default_enabled': true,
        'url': 'https://t.me/dczloda',
        'preview_url': 'https://t.me/s/dczloda',
      },
      {
        'id': 'lvivtp',
        'title': 'Типовий Львів',
        'description': 'Міський канал',
        'kind': 'unofficial',
        'scope': 'region',
        'default_enabled': false,
        'url': 'https://t.me/lvivtp',
        'preview_url': 'https://t.me/s/lvivtp',
      },
    ],
  };
}

/// Сервер у тестах: віддає заготовлений статус або помилку.
class FakeApi implements RegionApi {
  FakeApi({this.status, this.error, this.channels = const []});

  RegionStatus? status;
  ApiException? error;
  List<Channel> channels;
  int regionCalls = 0;

  @override
  Future<RegionStatus> fetchRegion(String uid) async {
    regionCalls++;
    final error = this.error;
    if (error != null) {
      throw error;
    }
    return status!;
  }

  @override
  Future<List<Channel>> fetchChannels(String uid) async => channels;
}
