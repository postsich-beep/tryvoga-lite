import 'dart:convert';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

http.Response jsonResponse(Object? body, [int status = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}

ApiClient clientWith(MockClientHandler handler) {
  return ApiClient(
    baseUrl: 'https://example.test/',
    httpClient: MockClient(handler),
    timeout: const Duration(milliseconds: 50),
  );
}

Matcher throwsApi(ApiErrorKind kind) {
  return throwsA(isA<ApiException>().having((e) => e.kind, 'kind', kind));
}

void main() {
  test('запитує статус регіону на сервері', () async {
    final requests = <http.Request>[];
    final client = clientWith((request) async {
      requests.add(request);
      return jsonResponse(partialJson());
    });

    final status = await client.fetchRegion('27');

    expect(status.coverage, Coverage.partial);
    expect(requests.single.url.toString(), 'https://example.test/v1/regions/27');
    expect(requests.single.headers['Accept'], 'application/json');
  });

  test('запитує перелік каналів', () async {
    final requests = <http.Request>[];
    final client = clientWith((request) async {
      requests.add(request);
      return jsonResponse(channelsJson());
    });

    final channels = await client.fetchChannels('27');

    expect(channels, hasLength(2));
    expect(requests.single.url.path, '/v1/regions/27/channels');
  });

  test('запитує базу міст області', () async {
    final requests = <http.Request>[];
    final client = clientWith((request) async {
      requests.add(request);
      return jsonResponse(placesJson());
    });

    final places = await client.fetchPlaces('27');

    expect(places.places.map((p) => p.name), ['Львів', 'Борислав', 'Східниця']);
    expect(places.places.first.channels.first.official, isTrue);
    expect(places.national.single.subscribers, 2560000);
    expect(requests.single.url.path, '/v1/regions/27/places');
  });

  test('старий сервер без бази міст — помилка сервера', () async {
    final client = clientWith((request) async => jsonResponse({'detail': 'Not Found'}, 404));

    expect(client.fetchPlaces('27'), throwsApi(ApiErrorKind.server));
  });

  test('розрізняє відповіді сервера про відсутність даних', () async {
    Future<RegionStatus> fetch(int status, String code) {
      final body = {
        'detail': {'code': code, 'message': 'текст'},
      };
      return clientWith((_) async => jsonResponse(body, status)).fetchRegion('27');
    }

    await expectLater(fetch(503, 'no_data'), throwsApi(ApiErrorKind.noData));
    await expectLater(fetch(503, 'too_old'), throwsApi(ApiErrorKind.noData));
    await expectLater(fetch(503, 'not_configured'), throwsApi(ApiErrorKind.notConfigured));
    await expectLater(fetch(404, 'region_not_covered'), throwsApi(ApiErrorKind.notCovered));
    await expectLater(fetch(404, 'unknown_region'), throwsApi(ApiErrorKind.server));
    await expectLater(fetch(500, 'щось'), throwsApi(ApiErrorKind.server));
  });

  test('помилка без зрозумілого тіла — помилка сервера', () async {
    final client = clientWith((_) async => http.Response('<html>502</html>', 502));

    await expectLater(client.fetchRegion('27'), throwsApi(ApiErrorKind.server));
  });

  test('успішна відповідь, яку не вдалося розібрати, — не «тривог немає»', () async {
    final notJson = clientWith((_) async => http.Response('<html></html>', 200));
    final wrongShape = clientWith((_) async => jsonResponse({'status': 'none'}));
    final unknownStatus = clientWith(
      (_) async => jsonResponse(quietJson()..['status'] = 'something_new'),
    );

    await expectLater(notJson.fetchRegion('27'), throwsApi(ApiErrorKind.badResponse));
    await expectLater(wrongShape.fetchRegion('27'), throwsApi(ApiErrorKind.badResponse));
    await expectLater(unknownStatus.fetchRegion('27'), throwsApi(ApiErrorKind.badResponse));
  });

  test('обрив зв\'язку — немає зв\'язку із сервером', () async {
    final client = clientWith((_) async => throw http.ClientException('немає мережі'));

    await expectLater(client.fetchRegion('27'), throwsApi(ApiErrorKind.offline));
  });

  test('сервер не відповів вчасно — немає зв\'язку із сервером', () async {
    final client = clientWith((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return jsonResponse(quietJson());
    });

    await expectLater(client.fetchRegion('27'), throwsApi(ApiErrorKind.offline));
  });
}
