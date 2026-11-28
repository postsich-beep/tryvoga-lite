import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/map_screen.dart';
import 'package:chutky/ui/theme.dart';
import 'package:chutky/ui/update_dialog.dart';
import 'package:chutky/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';
import 'update_service_test.dart' show FakePlatform;

void main() {
  late Directory dir;
  late FakePlatform platform;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('chutky_dialog_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    platform = FakePlatform(installed: 12, dir: dir);
  });

  UpdateService service({int code = 13, int apkStatus = 200, String? notes}) {
    final created = UpdateService(
      platform: platform,
      baseUrl: 'https://example.test/releases',
      client: MockClient((request) async {
        if (request.url.path.endsWith('version.json')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'code': code, 'notes': ?notes})),
            200,
          );
        }
        return http.Response.bytes(const [1, 2, 3], apkStatus);
      }),
    );
    addTearDown(created.dispose);
    return created;
  }

  /// Файл нової збірки вже завантажено: оновлення одразу переходить до встановлення.
  void downloaded() {
    File('${dir.path}/${UpdateService.fileName}').writeAsBytesSync(const [1, 2, 3]);
  }

  Future<void> open(WidgetTester tester, UpdateService updates) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => UpdateDialog.show(context, updates),
              child: const Text('відкрити'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('відкрити'));
    await tester.pumpAndSettle();
  }

  testWidgets('вікно називає збірку; «Оновити» відкриває встановлення Android і закривається', (
    tester,
  ) async {
    final updates = service();
    await tester.runAsync(updates.check);
    downloaded();
    await open(tester, updates);

    expect(find.text('Є нова версія «Відбій»'), findsOneWidget);
    expect(find.textContaining('Вийшла збірка 13'), findsOneWidget);
    expect(find.textContaining('завантажувати файл заново не потрібно'), findsOneWidget);

    await tester.tap(find.byKey(const Key('update-go')));
    await tester.pumpAndSettle();

    expect(platform.installCalls, 1);
    expect(updates.stage, UpdateStage.installing);
    expect(find.byType(UpdateDialog), findsNothing);
  });

  testWidgets('Android 12+: «Оновити» — вікно «готове», роботу не перериває', (tester) async {
    platform.silentMode = true;
    final updates = service();
    await tester.runAsync(updates.check);
    downloaded();
    await open(tester, updates);

    await tester.tap(find.byKey(const Key('update-go')));
    await tester.pumpAndSettle();

    expect(find.text('Оновлення готове'), findsOneWidget);
    expect(find.textContaining('щойно ви згорнете «Відбій»'), findsOneWidget);
    expect(platform.onLeaveCalls, 1);
    expect(platform.installCalls, 0);

    await tester.tap(find.byKey(const Key('update-now')));
    await tester.pumpAndSettle();

    expect(platform.installCalls, 1);
    expect(find.text('Встановлюю оновлення'), findsOneWidget);
  });

  testWidgets('вікно показує «Що нового», якщо воно є у файлі версії', (tester) async {
    final updates = service(notes: '• Тривоги з\'являються одразу.');
    await tester.runAsync(updates.check);
    await open(tester, updates);

    expect(find.text('Що нового'), findsOneWidget);
    expect(find.byKey(const Key('update-notes')), findsOneWidget);
    expect(find.text('• Тривоги з\'являються одразу.'), findsOneWidget);
  });

  testWidgets('без «Що нового» — лише про збірку', (tester) async {
    final updates = service();
    await tester.runAsync(updates.check);
    await open(tester, updates);

    expect(find.text('Що нового'), findsNothing);
  });

  testWidgets('«Пізніше» закриває вікно, а оновлення лишається доступним', (tester) async {
    final updates = service();
    await tester.runAsync(updates.check);
    await open(tester, updates);

    await tester.tap(find.byKey(const Key('update-later')));
    await tester.pumpAndSettle();

    expect(find.byType(UpdateDialog), findsNothing);
    expect(updates.stage, UpdateStage.available);
    expect(platform.installCalls, 0);
  });

  testWidgets('без дозволу Android вікно пояснює, що ввімкнути, і чекає', (tester) async {
    platform.allowed = false;
    final updates = service();
    await tester.runAsync(updates.check);
    downloaded();
    await open(tester, updates);

    await tester.tap(find.byKey(const Key('update-go')));
    await tester.pumpAndSettle();

    expect(find.text('Потрібен дозвіл Android'), findsOneWidget);
    expect(find.textContaining('Дозволити з цього джерела'), findsOneWidget);
    expect(find.text('Продовжити'), findsOneWidget);
  });

  testWidgets('файл не завантажився — вікно пропонує повторити', (tester) async {
    final updates = service(apkStatus: 404);
    await tester.runAsync(updates.check);
    await open(tester, updates);

    await tester.tap(find.byKey(const Key('update-go')));
    await tester.pumpAndSettle();

    expect(find.text('Не вдалося оновити'), findsOneWidget);
    expect(find.text('Повторити'), findsOneWidget);
    expect(platform.installCalls, 0);
  });

  group('карта', () {
    Future<void> showMap(WidgetTester tester, UpdateService updates) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: MapScreen(
            api: FakeApi(map: MapStatus.fromJson(mapJson())),
            settings: SettingsController(),
            geo: testGeo(),
            clock: () => testNow,
            openLink: (_) async {},
            oblastGeoLoader: loadTestOblastGeo,
            updates: updates,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      // Вікно з'являється після кадру й має коротку анімацію.
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('нова збірка — карта сама показує вікно оновлення, один раз', (tester) async {
      final updates = service();
      await showMap(tester, updates);

      expect(find.byType(UpdateDialog), findsOneWidget);
      expect(find.textContaining('Вийшла збірка 13'), findsOneWidget);

      await tester.tap(find.byKey(const Key('update-later')));
      await settle(tester);
      expect(find.byType(UpdateDialog), findsNothing);

      // Повторна перевірка не показує вікно вдруге для тієї самої збірки:
      // лишається смужка з кнопкою «Оновити».
      await tester.runAsync(() => updates.check(force: true));
      await settle(tester);
      expect(find.byType(UpdateDialog), findsNothing);
      expect(find.text('Оновити'), findsOneWidget);
    });

    testWidgets('без нової збірки вікна немає', (tester) async {
      final updates = service(code: 12);
      await showMap(tester, updates);

      expect(find.byType(UpdateDialog), findsNothing);
    });
  });
}
