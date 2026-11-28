// Знімки екрана для перегляду вигляду застосунку без телефона.
//
// Звичайний запуск тестів цей файл пропускає. Знімки робить workflow
// app-screenshots: він задає теку зі шрифтами й запускає
// `flutter test --update-goldens test/screenshots_test.dart`.
import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/geo/geo_data.dart';
import 'package:chutky/geo/oblast_geo.dart';
import 'package:chutky/location/locator.dart';
import 'package:chutky/news/telegram_posts.dart';
import 'package:chutky/state/region_controller.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/channel_feed.dart';
import 'package:chutky/ui/map_screen.dart';
import 'package:chutky/ui/place_screen.dart';
import 'package:chutky/ui/region_screen.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

final String? fontsDir = Platform.environment['CHUTKY_FONTS_DIR'];

Future<void> loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final name in files) {
    final file = File('$fontsDir/$name');
    if (file.existsSync()) {
      loader.addFont(file.readAsBytes().then((bytes) => ByteData.view(bytes.buffer)));
    }
  }
  await loader.load();
}

void main() {
  final skip = fontsDir == null ? 'Теку зі шрифтами не задано' : null;

  setUpAll(() async {
    if (fontsDir == null) {
      return;
    }
    await loadFont('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
    await loadFont('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });

  Future<void> capture(
    WidgetTester tester, {
    required String name,
    required Brightness brightness,
    required Widget Function(SettingsController settings) screen,
    Map<String, Object> prefs = const {},
    Future<void> Function()? prepare,
    Size physicalSize = const Size(1080, 2340),
    double pixelRatio = 2.75,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final settings = SettingsController();
    await settings.load();

    // Типово — екран телефона: 393 × 851 умовних пікселів.
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);

    const key = ValueKey('screen');
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(brightness),
          home: screen(settings),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await prepare?.call();

    await expectLater(find.byKey(key), matchesGoldenFile('screenshots/$name.png'));
  }

  // Вертикальний перелік екрана області (у картці новин є ще й горизонтальний перемикач).
  final regionScroll = find.descendant(
    of: find.byKey(const Key('region-list')),
    matching: find.byType(Scrollable),
  ).first;

  // Справжня карта області з ресурсів застосунку.
  Future<OblastGeo> realOblastGeo(String uid) {
    return SynchronousFuture(
      OblastGeo.fromJson(jsonDecode(File(OblastGeo.assetPath(uid)).readAsStringSync())),
    );
  }

  // Топ новин для знімків: тестові дописи вигаданих каналів, не справжні новини.
  List<TelegramPost> sampleNews() {
    const a = 'Тестовий канал А';
    const b = 'Тестовий канал Б';
    return [
      newsPost('test_a', '5', 'Графік вивезення сміття на свята змінено\n\n'
          'У неділю машини не працюють, у понеділок вивозять за подвійним графіком. '
          'Деталі — на сайті міської ради.', title: a, hasPhoto: true, views: 48200, reactions: 1310),
      newsPost('test_b', '9', 'На Городоцькій до вечора ремонтують трамвайну колію\n'
          'Трамваї №2 і №7 їздять зміненим маршрутом.', title: b, ago: const Duration(minutes: 12),
          views: 9300, reactions: 214),
      newsPost('test_a', '4', 'Відкрили ще один пункт незламності біля залізничного вокзалу\n'
          'Працює цілодобово, є генератор і Wi-Fi.', title: a, ago: const Duration(minutes: 31)),
      newsPost('test_b', '8', 'Завтра в області до +4 і мокрий сніг\n'
          'Водіїв просять не поспішати на трасі Київ — Чоп.', title: b, ago: const Duration(minutes: 55)),
      newsPost('test_a', '3', 'Черги на кордоні: найбільша — у пункті пропуску Шегині\n'
          'Очікування — близько трьох годин.', title: a, ago: const Duration(hours: 1, minutes: 20)),
      newsPost('test_b', '7', 'У середмісті перекриють рух через ярмарок\n'
          'З п\'ятниці до неділі.', title: b, ago: const Duration(hours: 2)),
    ];
  }

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required FakeApi api,
    Brightness brightness = Brightness.light,
    LatLng? myPoint,
  }) {
    return capture(
      tester,
      name: name,
      brightness: brightness,
      screen: (settings) => RegionScreen(
        myPoint: myPoint,
        api: api,
        settings: settings,
        regionUid: '27',
        clock: () => testNow,
        openLink: (_) async {},
        oblastGeoLoader: realOblastGeo,
        news: FakeNews(sampleNews()),
      ),
    );
  }

  Future<void> shootMap(
    WidgetTester tester, {
    required String name,
    required FakeApi api,
    Brightness brightness = Brightness.light,
    Map<String, Object> prefs = const {},
  }) {
    // Справжні межі з ресурсів застосунку.
    final geo = GeoData.fromJson(jsonDecode(File(GeoData.assetPath).readAsStringSync()));
    return capture(
      tester,
      name: name,
      brightness: brightness,
      prefs: prefs,
      screen: (settings) => MapScreen(
        api: api,
        settings: settings,
        geo: geo,
        clock: () => testNow,
        openLink: (_) async {},
        // Кнопка «Де я» видима; сама геолокація на знімку не потрібна.
        locator: FakeLocator(const LocateResult.failed(LocateFailure.denied)),
        oblastGeoLoader: realOblastGeo,
      ),
    );
  }

  // Стан на 24 листопада 2026 року, 17:43 UTC: справжня відповідь сервера.
  MapStatus realMap() {
    return MapStatus.fromJson(
      jsonDecode(File('test/fixtures/map_real.json').readAsStringSync()),
    );
  }

  // Схід суцільно в тривозі, як на знімку з телефона 25.11: сусідні області
  // одного рівня мають різні відтінки, тож межу між ними видно.
  MapStatus eastAlertMap() {
    final json =
        jsonDecode(File('test/fixtures/map_real.json').readAsStringSync()) as Map<String, dynamic>;
    const red = {'9', '12', '16', '22', '28', '29'};
    const yellow = {'20', '23'};
    bool changed(Object? uid) => red.contains(uid) || yellow.contains(uid);
    final oblasts = [
      for (final oblast in (json['oblasts'] as List<Object?>).cast<Map<String, dynamic>>())
        if (changed(oblast['uid']))
          {
            ...oblast,
            'covered': true,
            'status': 'active',
            'alert_level': red.contains(oblast['uid']) ? 'red' : 'yellow',
            'started_at': '2026-11-25T07:40:00Z',
          }
        else
          oblast,
    ];
    final areas = [
      for (final area in (json['areas'] as List<Object?>).cast<Map<String, dynamic>>())
        if (!changed(area['oblast_uid'])) area,
      for (final oblast in oblasts)
        if (changed(oblast['uid']))
          {
            'uid': oblast['uid'],
            'title': oblast['title'],
            'type': 'oblast',
            'oblast_uid': oblast['uid'],
            'raion': null,
            'alert_level': oblast['alert_level'],
            'alert_types': ['air_raid'],
            'started_at': '2026-11-25T07:40:00Z',
          },
    ];
    return MapStatus.fromJson({...json, 'oblasts': oblasts, 'areas': areas});
  }

  testWidgets('схід у тривозі: відтінки сусідніх областей, світла тема', skip: skip != null, (
    tester,
  ) async {
    await shootMap(tester, name: 'map_east_light', api: FakeApi(map: eastAlertMap()));
  });

  testWidgets('схід у тривозі: відтінки сусідніх областей, темна тема', skip: skip != null, (
    tester,
  ) async {
    await shootMap(
      tester,
      name: 'map_east_dark',
      api: FakeApi(map: eastAlertMap()),
      brightness: Brightness.dark,
    );
  });

  testWidgets('карта, світла тема', skip: skip != null, (tester) async {
    await shootMap(tester, name: 'map_light', api: FakeApi(map: realMap()));
  });

  testWidgets('карта, темна тема', skip: skip != null, (tester) async {
    await shootMap(
      tester,
      name: 'map_dark',
      api: FakeApi(map: realMap()),
      brightness: Brightness.dark,
    );
  });

  testWidgets('«Мої міста» на карті: тривога, спокій і «невідомо», світла тема', skip: skip != null, (
    tester,
  ) async {
    // Южне без громади й району в базі, а в Одеському районі тривога: не «спокійно», а «?».
    String fav(String oblast, String place, String name, [String? raion, String? hromada]) =>
        jsonEncode({
          'oblast': oblast,
          'place': place,
          'name': name,
          'raion': ?raion,
          'hromada': ?hromada,
        });
    await shootMap(
      tester,
      name: 'map_favorites_light',
      api: FakeApi(map: realMap()),
      prefs: {
        'favorite_places': [
          fav('27', 'lviv', 'Львів', '90', '845'),
          fav('22', 'kharkiv', 'Харків', '124', '1293'),
          fav('18', 'iuzhne', 'Южне'),
          fav('18', 'odesa', 'Одеса', '104', '964'),
        ],
      },
    );
  });

  testWidgets('карта без зв\'язку', skip: skip != null, (tester) async {
    await shootMap(
      tester,
      name: 'map_offline_light',
      api: FakeApi(mapError: const ApiException(ApiErrorKind.offline)),
    );
  });

  final channels = Channel.listFromJson(channelsJson());

  testWidgets('тривог немає, світла тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'quiet_light',
      api: FakeApi(status: RegionStatus.fromJson(quietJson()), channels: channels),
    );
  });

  testWidgets('жовтий рівень у районі, світла тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'partial_yellow_light',
      api: FakeApi(status: RegionStatus.fromJson(partialJson()), channels: channels),
    );
  });

  // Жовтий рівень у Львівському районі, червоний у Дрогобицькій і Бродівській громадах.
  RegionStatus hromadaAlerts() {
    final json = partialJson();
    json['alerts'] = [
      ...json['alerts'] as List<Object?>,
      alertJson(uid: '868', title: 'Дрогобицька територіальна громада', type: 'hromada'),
      alertJson(uid: '872', title: 'Бродівська територіальна громада', type: 'hromada'),
    ];
    return RegionStatus.fromJson(json);
  }

  testWidgets('район і окремі громади, світла тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'hromadas_light',
      api: FakeApi(status: hromadaAlerts(), channels: channels),
      // Телефон у Львові: позначка на карті й назва громади під нею.
      myPoint: const LatLng(49.84, 24.03),
    );
  });

  testWidgets('район і окремі громади, темна тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'hromadas_dark',
      api: FakeApi(status: hromadaAlerts(), channels: channels),
      brightness: Brightness.dark,
    );
  });

  testWidgets('червоний рівень в усій області, темна тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'active_red_dark',
      api: FakeApi(
        status: RegionStatus.fromJson(activeWithThreatsJson()),
        channels: channels,
      ),
      brightness: Brightness.dark,
    );
  });

  testWidgets('немає зв\'язку, темна тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'offline_dark',
      api: FakeApi(error: const ApiException(ApiErrorKind.offline)),
      brightness: Brightness.dark,
    );
  });

  // База міст Львівщини: справжня відповідь сервера з гілки бази місць.
  RegionPlaces lvivPlaces() {
    return RegionPlaces.fromJson(
      jsonDecode(File('test/fixtures/places_27.json').readAsStringSync()),
    );
  }

  testWidgets('область із переліком міст, світла тема', skip: skip != null, (tester) async {
    await shoot(
      tester,
      name: 'places_region_light',
      api: FakeApi(status: hromadaAlerts(), channels: channels, places: lvivPlaces()),
    );
  });

  testWidgets('топ-10 каналів області, світла тема', skip: skip != null, (tester) async {
    await capture(
      tester,
      name: 'region_top_light',
      brightness: Brightness.light,
      screen: (settings) => RegionScreen(
        api: FakeApi(status: hromadaAlerts(), channels: channels, places: lvivPlaces()),
        settings: settings,
        regionUid: '27',
        clock: () => testNow,
        openLink: (_) async {},
        oblastGeoLoader: realOblastGeo,
        news: FakeNews(sampleNews()),
      ),
      prepare: () async {
        // Прокрутити до переліку каналів.
        final list = find.byKey(const Key('region-unofficial'));
        await tester.scrollUntilVisible(list, 300, scrollable: regionScroll);
        await tester.drag(regionScroll, const Offset(0, -160));
        await tester.pump();
      },
    );
  });

  // Планшет боком, як у власника: 1280 × 800 умовних пікселів.
  for (final brightness in Brightness.values) {
    testWidgets('область на планшеті, ${brightness.name}', skip: skip != null, (tester) async {
      await capture(
        tester,
        name: 'region_tablet_${brightness.name}',
        brightness: brightness,
        physicalSize: const Size(2560, 1600),
        pixelRatio: 2,
        screen: (settings) => RegionScreen(
          api: FakeApi(status: hromadaAlerts(), channels: channels, places: lvivPlaces()),
          settings: settings,
          regionUid: '27',
          clock: () => testNow,
          openLink: (_) async {},
          oblastGeoLoader: realOblastGeo,
          news: FakeNews(sampleNews()),
        ),
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('топ новин області, ${brightness.name}', skip: skip != null, (tester) async {
      await capture(
        tester,
        name: 'region_news_${brightness.name}',
        brightness: brightness,
        screen: (settings) => RegionScreen(
          api: FakeApi(status: hromadaAlerts(), channels: channels, places: lvivPlaces()),
          settings: settings,
          regionUid: '27',
          clock: () => testNow,
          openLink: (_) async {},
          oblastGeoLoader: realOblastGeo,
          news: FakeNews(sampleNews()),
        ),
        prepare: () async {
          // Прокрутити так, щоб новини були вгорі екрана, і розгорнути першу.
          final header = find.text('Топ новин області');
          await tester.scrollUntilVisible(header, 300, scrollable: regionScroll);
          await tester.pump();
          final top = tester.getTopLeft(header).dy;
          await tester.drag(regionScroll, Offset(0, -(top - 60)));
          await tester.pump();
          await tester.tap(find.text('Графік вивезення сміття на свята змінено'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('стрічка каналу на весь екран, ${brightness.name}', skip: skip != null, (
      tester,
    ) async {
      final channel = lvivPlaces().oblastChannels.firstWhere((c) => !c.official);
      await capture(
        tester,
        name: 'feed_${brightness.name}',
        brightness: brightness,
        screen: (settings) => ChannelFeedPage(
          channel: channel,
          // Справжні дописи показує вебперегляд Telegram; тут — його місце.
          feed: const ColoredBox(
            color: Color(0xFF1E2329),
            child: Center(
              child: Text('дописи каналу', style: TextStyle(color: Color(0xFFB8BEC7))),
            ),
          ),
        ),
      );
    });
  }

  Future<void> shootPlace(
    WidgetTester tester, {
    required String name,
    required String placeId,
    required RegionStatus status,
    Brightness brightness = Brightness.light,
  }) async {
    final places = lvivPlaces();
    final controller = RegionController(
      api: FakeApi(status: status, places: places),
      regionUid: '27',
      clock: () => testNow,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await capture(
      tester,
      name: name,
      brightness: brightness,
      screen: (settings) => PlaceScreen(
        controller: controller,
        places: places,
        place: places.places.firstWhere((p) => p.id == placeId),
        settings: settings,
        openLink: (_) async {},
        feedBuilder: (channel) => Text(channel.title),
        clock: () => testNow,
      ),
    );
  }

  testWidgets('екран Львова, світла тема', skip: skip != null, (tester) async {
    await shootPlace(
      tester,
      name: 'place_lviv_light',
      placeId: 'lviv',
      status: RegionStatus.fromJson(quietJson()),
    );
  });

  testWidgets('екран Львова: тривога невідомого типу — «застосунок не знає»', skip: skip != null, (
    tester,
  ) async {
    // Єдина тривога в області — у місцевості нового, невідомого застосунку типу.
    final json = partialJson();
    json['alerts'] = [alertJson(uid: '99999', title: 'Нова місцевість', type: 'unknown')];
    await shootPlace(
      tester,
      name: 'place_unknown_light',
      placeId: 'lviv',
      status: RegionStatus.fromJson(json),
    );
  });

  testWidgets('екран Дрогобича з тривогою в громаді, темна тема', skip: skip != null, (
    tester,
  ) async {
    await shootPlace(
      tester,
      name: 'place_drohobych_dark',
      placeId: 'drohobych',
      status: hromadaAlerts(),
      brightness: Brightness.dark,
    );
  });
}
