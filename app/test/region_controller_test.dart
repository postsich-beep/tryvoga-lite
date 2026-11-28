import 'dart:async';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/state/region_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late DateTime now;
  late FakeApi api;

  RegionController controller() {
    final created = RegionController(api: api, regionUid: '27', clock: () => now);
    addTearDown(created.dispose);
    return created;
  }

  setUp(() {
    now = testNow;
    api = FakeApi(
      status: RegionStatus.fromJson(partialJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
  });

  test('до першої відповіді статусу й помилки немає', () {
    final c = controller();

    expect(c.status, isNull);
    expect(c.error, isNull);
    expect(c.isStale, isFalse);
  });

  test('успішне оновлення дає статус і канали', () async {
    final c = controller();
    var notified = 0;
    c.addListener(() => notified++);

    await c.refresh();

    expect(c.status?.coverage, Coverage.partial);
    expect(c.error, isNull);
    expect(c.isStale, isFalse);
    expect(c.receivedAt, testNow);
    expect(c.channels, hasLength(2));
    // Спершу статус, не чекаючи переліку міст і каналів, потім — канали.
    expect(notified, 2);

    // Бази міст сервер не віддав: застосунок пробує ще двічі, і кожна спроба
    // знову показує статус, не чекаючи переліку.
    await c.refresh();
    expect(notified, 4);
    await c.refresh();
    expect(notified, 6);

    await c.refresh();
    // Далі перелік уже є: одне сповіщення на оновлення.
    expect(notified, 7);
  });

  test('помилка не стирає попередній статус, але позначає його застарілим', () async {
    final c = controller();
    await c.refresh();

    api.error = const ApiException(ApiErrorKind.offline);
    now = now.add(const Duration(seconds: 15));
    await c.refresh();

    expect(c.status?.coverage, Coverage.partial);
    expect(c.error?.kind, ApiErrorKind.offline);
    expect(c.isStale, isTrue);
  });

  test('успіх після помилки знімає позначку застарілих даних', () async {
    final c = controller();
    api.error = const ApiException(ApiErrorKind.noData);
    await c.refresh();
    expect(c.status, isNull);
    expect(c.error?.kind, ApiErrorKind.noData);

    api.error = null;
    await c.refresh();

    expect(c.status, isNotNull);
    expect(c.error, isNull);
    expect(c.isStale, isFalse);
  });

  test('без підтвердження статус спершу застарілий, а згодом не показується', () async {
    final c = controller();
    await c.refresh();

    now = testNow.add(const Duration(seconds: 46));
    expect(c.status, isNotNull);
    expect(c.isStale, isTrue);

    now = testNow.add(const Duration(minutes: 10, seconds: 1));
    expect(c.status, isNull);
    expect(c.isStale, isFalse);
  });

  test('«тривог немає» показується лише зі свіжих даних', () async {
    api.status = RegionStatus.fromJson(quietJson());
    final c = controller();
    expect(c.calmTrusted, isFalse);

    await c.refresh();
    expect(c.calmTrusted, isTrue);

    // Одна невдала спроба спокою не скасовує.
    api.error = const ApiException(ApiErrorKind.offline);
    now = now.add(const Duration(seconds: 15));
    await c.refresh();
    expect(c.calmTrusted, isTrue);

    // Але дані, старші за 45 с (наприклад, після повернення з фону), — так.
    now = testNow.add(const Duration(seconds: 46));
    expect(c.status, isNotNull);
    expect(c.calmTrusted, isFalse);
  });

  test('позначка сервера «застаріло» — спокою не показувати', () async {
    api.status = RegionStatus.fromJson(quietJson(stale: true));
    final c = controller();
    await c.refresh();
    expect(c.calmTrusted, isFalse);
  });

  test('позначка сервера про застарілі дані передається далі', () async {
    api.status = RegionStatus.fromJson(quietJson(stale: true));
    final c = controller();

    await c.refresh();

    expect(c.status?.coverage, Coverage.none);
    expect(c.isStale, isTrue);
  });

  test('помилка каналів не заважає статусу, перелік запитується знову', () async {
    final flaky = _FlakyChannelsApi(api);
    final c = RegionController(api: flaky, regionUid: '27', clock: () => now);
    addTearDown(c.dispose);

    await c.refresh();
    expect(c.status, isNotNull);
    expect(c.channels, isEmpty);

    await c.refresh();
    expect(c.channels, hasLength(2));
    expect(flaky.channelCalls, 2);

    await c.refresh();
    expect(flaky.channelCalls, 2);
  });

  test('база міст замінює старий перелік каналів', () async {
    api.places = RegionPlaces.fromJson(placesJson());
    final c = RegionController(api: api, regionUid: '27', clock: () => now);
    addTearDown(c.dispose);

    await c.refresh();

    expect(c.places?.places.map((p) => p.id), ['lviv', 'boryslav', 'skhidnytsia']);
    // Картка області: канали області, далі загальнонаціональні.
    expect(c.channels.map((ch) => ch.id), ['lvivskaODA', 'lvivych_news', 'vanek_nikolaev']);

    await c.refresh();
    expect(api.placesCalls, 1);
  });

  test('міста й канали з\'являються, поки статус ще в дорозі', () async {
    final hanging = _HangingStatusApi(RegionPlaces.fromJson(placesJson()));
    final c = RegionController(api: hanging, regionUid: '27', clock: () => now);
    addTearDown(c.dispose);
    var notified = 0;
    c.addListener(() => notified++);

    unawaited(c.refresh());
    await Future<void>.delayed(Duration.zero);

    expect(c.status, isNull);
    expect(c.places?.places, isNotEmpty);
    expect(notified, 1);
  });

  test('старий сервер без бази міст: лишається перелік каналів, після кількох відмов повторів немає', () async {
    final c = RegionController(api: api, regionUid: '27', clock: () => now);
    addTearDown(c.dispose);

    for (var i = 0; i < RegionController.placesAttempts + 2; i++) {
      await c.refresh();
    }

    expect(c.places, isNull);
    expect(c.channels, hasLength(2));
    expect(api.placesCalls, RegionController.placesAttempts);
  });

  test('тимчасова відмова сервера: база міст приходить з наступним оновленням', () async {
    final c = RegionController(api: api, regionUid: '27', clock: () => now);
    addTearDown(c.dispose);

    await c.refresh();
    expect(c.places, isNull);

    api.places = RegionPlaces.fromJson(placesJson());
    await c.refresh();

    expect(c.places?.places, isNotEmpty);
    expect(api.placesCalls, 2);
  });

  test('після зупинки й знищення запитів більше немає', () async {
    final c = RegionController(api: api, regionUid: '27', clock: () => now);
    c.start();
    await Future<void>.delayed(Duration.zero);
    expect(api.regionCalls, 1);

    c.stop();
    c.dispose();
    await c.refresh();

    expect(api.regionCalls, 1);
  });
}

class _FlakyChannelsApi implements RegionApi {
  _FlakyChannelsApi(this._inner);

  final FakeApi _inner;
  int channelCalls = 0;

  @override
  Future<MapStatus> fetchMap() => _inner.fetchMap();

  @override
  Future<RegionStatus> fetchRegion(String uid) => _inner.fetchRegion(uid);

  @override
  Future<RegionPlaces> fetchPlaces(String uid) => _inner.fetchPlaces(uid);

  @override
  Future<List<Channel>> fetchChannels(String uid) async {
    channelCalls++;
    if (channelCalls == 1) {
      throw const ApiException(ApiErrorKind.offline);
    }
    return _inner.fetchChannels(uid);
  }
}

/// Статус не приходить (погана мережа), а вбудована база міст — одразу.
class _HangingStatusApi extends FakeApi {
  _HangingStatusApi(RegionPlaces places) : super(places: places);

  @override
  Future<RegionStatus> fetchRegion(String uid) => Completer<RegionStatus>().future;
}
