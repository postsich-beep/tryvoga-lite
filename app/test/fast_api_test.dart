import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/fast_api.dart';
import 'package:chutky/api/mirror.dart';
import 'package:chutky/api/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

void main() {
  group('hedge', () {
    const after = Duration(milliseconds: 60);

    test('сервер відповів швидко — запасне джерело не потрібне', () async {
      var fallbackCalls = 0;
      final value = await hedge(
        () async => 'сервер',
        () async {
          fallbackCalls++;
          return 'дзеркало';
        },
        after: after,
      );
      expect(value, 'сервер');
      await Future<void>.delayed(after * 2);
      expect(fallbackCalls, 0);
    });

    test('сервер прокидається — показується запасне джерело', () async {
      final server = Completer<String>();
      final watch = Stopwatch()..start();
      final value = await hedge(() => server.future, () async => 'дзеркало', after: after);
      expect(value, 'дзеркало');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      server.complete('сервер');
    });

    test('сервер відповів помилкою — запасне джерело одразу', () async {
      final watch = Stopwatch()..start();
      final value = await hedge(
        () async => throw const ApiException(ApiErrorKind.noData),
        () async => 'дзеркало',
        after: const Duration(seconds: 5),
      );
      expect(value, 'дзеркало');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('обидва не відповіли — помилка сервера', () async {
      await expectLater(
        hedge<String>(
          () async => throw const ApiException(ApiErrorKind.offline),
          () async => throw const ApiException(ApiErrorKind.badResponse),
          after: after,
        ),
        throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.offline)),
      );
    });

    test('запасне не відповіло, а сервер згодом відповів — дані сервера', () async {
      final server = Completer<String>();
      final result = hedge(
        () => server.future,
        () async => throw const ApiException(ApiErrorKind.offline),
        after: after,
      );
      await Future<void>.delayed(after * 2);
      server.complete('сервер');
      expect(await result, 'сервер');
    });

    test('без запасного джерела — лише сервер', () async {
      expect(await hedge(() async => 'сервер', null, after: after), 'сервер');
    });
  });

  group('FastApi', () {
    final tree = MirrorTree.fromJson(
      jsonDecode(File('assets/alerts/regions.json').readAsStringSync()),
    );
    final alerts = File('test/fixtures/mirror/alerts_real.json').readAsStringSync();

    MirrorApi mirror({int? status}) => MirrorApi(
      baseUrl: 'https://mirror.test/api/v3',
      tree: () async => tree,
      httpClient: MockClient(
        (request) async => http.Response(
          alerts,
          status ?? 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
      clock: () => testNow,
    );

    test('сервер мовчить — карта з дзеркала за мить', () async {
      final api = FastApi(
        server: _SlowApi(),
        mirror: mirror(),
        hedgeAfter: const Duration(milliseconds: 50),
      );
      final map = await api.fetchMap();
      expect(map.source.name, MirrorApi.sourceName);
      expect(map.oblasts, hasLength(27));
      final kharkiv = map.oblasts.firstWhere((o) => o.uid == '22');
      expect(kharkiv.coverage, Coverage.active);
    });

    test('область з дзеркала, поки сервер прокидається', () async {
      final api = FastApi(
        server: _SlowApi(),
        mirror: mirror(),
        hedgeAfter: const Duration(milliseconds: 50),
      );
      final region = await api.fetchRegion('22');
      expect(region.coverage, Coverage.active);
      expect(region.source.name, MirrorApi.sourceName);
    });

    test('Севастополя в дереві немає — «немає даних», а не «тривог немає»', () async {
      final api = FastApi(
        server: _SlowApi(failAfter: const Duration(milliseconds: 150)),
        mirror: mirror(),
        hedgeAfter: const Duration(milliseconds: 50),
      );
      await expectLater(
        api.fetchRegion('30'),
        throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.offline)),
      );
    });

    test('дзеркало відповіло помилкою — лишається відповідь сервера', () async {
      final status = RegionStatus.fromJson(partialJson());
      final api = FastApi(
        server: FakeApi(status: status),
        mirror: mirror(status: 503),
        hedgeAfter: const Duration(milliseconds: 1),
      );
      final region = await api.fetchRegion('27');
      expect(region.source.name, status.source.name);
    });

    test('міста області — з вбудованої бази, поки сервер мовчить', () async {
      final bundled = RegionPlaces.fromJson(placesJson());
      final api = FastApi(
        server: _SlowApi(),
        places: (uid) async => bundled,
        placesHedgeAfter: const Duration(milliseconds: 20),
      );
      final places = await api.fetchPlaces('27');
      expect(places.places.first.hromadaUid, '845');
    });

    test('сервер на іншому джерелі — у вбудованій базі немає ідентифікаторів громад', () async {
      final bundled = RegionPlaces.fromJson(placesJson());
      final json = partialJson();
      (json['source'] as Map<String, dynamic>)['name'] = 'alerts.in.ua';
      final server = _SlowApi(region: RegionStatus.fromJson(json));
      final api = FastApi(
        server: server,
        places: (uid) async => bundled,
        placesHedgeAfter: const Duration(milliseconds: 20),
      );
      await api.fetchRegion('27');
      final places = await api.fetchPlaces('27');
      expect(places.places.first.hromadaUid, isNull);
      expect(places.places.first.raionUid, isNull);
      expect(places.places.first.name, 'Львів');
    });

    test('швидкий сервер: наступного разу дзеркало не потрібне', () async {
      var mirrorCalls = 0;
      final mirrored = MirrorApi(
        baseUrl: 'https://mirror.test/api/v3',
        tree: () async => tree,
        httpClient: MockClient((request) async {
          mirrorCalls++;
          return http.Response(alerts, 200, headers: {'content-type': 'application/json'});
        }),
        clock: () => testNow,
        reuseFor: Duration.zero,
      );
      final server = FakeApi(status: RegionStatus.fromJson(partialJson()));
      final api = FastApi(server: server, mirror: mirrored, hedgeAfter: const Duration(seconds: 1));
      // Перший запит — до обох одразу (ще невідомо, чи сервер не спить).
      await api.fetchRegion('27');
      final afterFirst = mirrorCalls;
      // Сервер відповів швидко: далі дзеркало чекає своєї черги й не знадобиться.
      await api.fetchRegion('27');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(mirrorCalls, afterFirst);
      expect(server.regionCalls, 2);
    });

    test('сервер повільний: наступний запит одразу питає й дзеркало', () async {
      var mirrorCalls = 0;
      final mirrored = MirrorApi(
        baseUrl: 'https://mirror.test/api/v3',
        tree: () async => tree,
        httpClient: MockClient((request) async {
          mirrorCalls++;
          return http.Response(alerts, 200, headers: {'content-type': 'application/json'});
        }),
        clock: () => testNow,
        reuseFor: Duration.zero,
      );
      final api = FastApi(
        server: _SlowApi(failAfter: const Duration(milliseconds: 30)),
        mirror: mirrored,
        hedgeAfter: const Duration(seconds: 5),
        mirrorStickiness: Duration.zero,
      );
      await api.fetchRegion('22');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final watch = Stopwatch()..start();
      await api.fetchRegion('22');
      // Не чекали 5 с на сервер, що щойно не відповів.
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(mirrorCalls, 2);
    });

    test('після відповіді дзеркала 20 с першим питається дзеркало', () async {
      var now = testNow;
      final json = partialJson();
      (json['source'] as Map<String, dynamic>)['name'] = 'Сервер';
      final server = _DelayedApi(RegionStatus.fromJson(json));
      final api = FastApi(
        server: server,
        mirror: mirror(),
        hedgeAfter: const Duration(milliseconds: 300),
        clock: () => now,
      );
      // Сервер спить: першою відповідає дзеркало.
      server.delay = const Duration(milliseconds: 200);
      expect((await api.fetchRegion('27')).source.name, MirrorApi.sourceName);
      // Сервер прокинувся й відповідає миттєво, але його знімок може бути старшим:
      // 20 с лишаємося на дзеркалі.
      server.delay = Duration.zero;
      now = now.add(const Duration(seconds: 10));
      expect((await api.fetchRegion('27')).source.name, MirrorApi.sourceName);
      now = now.add(const Duration(seconds: 25));
      expect((await api.fetchRegion('27')).source.name, 'Сервер');
    });

    test('дзеркало без змін відповідає 304 — знімок той самий, час новий', () async {
      final etags = <String?>[];
      var now = testNow;
      final mirrored = MirrorApi(
        baseUrl: 'https://mirror.test/api/v3',
        tree: () async => tree,
        httpClient: MockClient((request) async {
          etags.add(request.headers['If-None-Match']);
          if (request.headers['If-None-Match'] == '"v1"') {
            return http.Response('', 304);
          }
          return http.Response(alerts, 200, headers: {'etag': '"v1"', 'content-type': 'application/json'});
        }),
        clock: () => now,
        reuseFor: Duration.zero,
      );
      final first = await mirrored.fetchMap();
      now = now.add(const Duration(seconds: 15));
      final second = await mirrored.fetchMap();
      expect(etags, [null, '"v1"']);
      expect(second.oblasts.map((o) => o.coverage), first.oblasts.map((o) => o.coverage));
      expect(second.source.checkedAt, now.toUtc());
    });

    test('вбудована база є для кожної області', () {
      final dir = Directory('assets/places');
      final uids = {
        for (final f in dir.listSync().whereType<File>())
          f.uri.pathSegments.last.replaceAll('.json', ''),
      };
      expect(uids, containsAll(tree.oblasts.keys));
      for (final uid in uids) {
        final places = RegionPlaces.fromJson(
          jsonDecode(File('assets/places/$uid.json').readAsStringSync()),
        );
        expect(places.uid, uid);
      }
    });
  });
}

/// Сервер, що відповідає областю із заданою затримкою.
class _DelayedApi extends _SlowApi {
  _DelayedApi(RegionStatus status) : super(region: status);

  Duration delay = Duration.zero;

  @override
  Future<RegionStatus> fetchRegion(String uid) async {
    await Future<void>.delayed(delay);
    return region!;
  }
}

/// Сервер, що прокидається: статус і міста не приходять, область — одразу, якщо задана.
class _SlowApi implements RegionApi {
  _SlowApi({this.region, this.failAfter});

  final RegionStatus? region;

  /// Через скільки запит обірветься, як після таймауту. null — не відповідає ніколи.
  final Duration? failAfter;

  Future<T> _never<T>() async {
    final failAfter = this.failAfter;
    if (failAfter == null) {
      return Completer<T>().future;
    }
    await Future<void>.delayed(failAfter);
    throw const ApiException(ApiErrorKind.offline);
  }

  @override
  Future<MapStatus> fetchMap() => _never();

  @override
  Future<RegionStatus> fetchRegion(String uid) async => region ?? await _never<RegionStatus>();

  @override
  Future<List<Channel>> fetchChannels(String uid) => _never();

  @override
  Future<RegionPlaces> fetchPlaces(String uid) => _never();
}
