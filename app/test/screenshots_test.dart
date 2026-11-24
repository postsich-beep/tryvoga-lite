// Знімки екрана для перегляду вигляду застосунку без телефона.
//
// Звичайний запуск тестів цей файл пропускає. Знімки робить workflow
// app-screenshots: він задає теку зі шрифтами й запускає
// `flutter test --update-goldens test/screenshots_test.dart`.
import 'dart:io';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/region_screen.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required FakeApi api,
    Brightness brightness = Brightness.light,
    bool unofficial = false,
  }) async {
    SharedPreferences.setMockInitialValues({'show_unofficial_channels': unofficial});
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
          home: RegionScreen(
            api: api,
            settings: settings,
            regionUid: '27',
            clock: () => testNow,
            openLink: (_) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await expectLater(find.byKey(key), matchesGoldenFile('screenshots/$name.png'));
  }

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
      unofficial: true,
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
