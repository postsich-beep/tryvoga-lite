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
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/map_screen.dart';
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
  }) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController();
    await settings.load();

    // Екран типового телефона: 393 × 851 умовних пікселів.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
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

    await expectLater(find.byKey(key), matchesGoldenFile('screenshots/$name.png'));
  }

  // Справжня карта області з ресурсів застосунку.
  Future<OblastGeo> realOblastGeo(String uid) {
    return SynchronousFuture(
      OblastGeo.fromJson(jsonDecode(File(OblastGeo.assetPath(uid)).readAsStringSync())),
    );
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
      ),
    );
  }

  Future<void> shootMap(
    WidgetTester tester, {
    required String name,
    required FakeApi api,
    Brightness brightness = Brightness.light,
  }) {
    // Справжні межі з ресурсів застосунку.
    final geo = GeoData.fromJson(jsonDecode(File(GeoData.assetPath).readAsStringSync()));
    return capture(
      tester,
      name: name,
      brightness: brightness,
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
}
