import 'dart:convert';
import 'dart:io';

import 'package:chutky/ui/update_banner.dart';
import 'package:chutky/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'update_service_test.dart' show FakePlatform;

void main() {
  late Directory dir;
  late FakePlatform platform;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('chutky_banner_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    platform = FakePlatform(installed: 12, dir: dir);
  });

  UpdateService service({int code = 13, int apkStatus = 200}) {
    final created = UpdateService(
      platform: platform,
      baseUrl: 'https://example.test/releases',
      client: MockClient((request) async {
        if (request.url.path.endsWith('version.json')) {
          return http.Response.bytes(utf8.encode(jsonEncode({'code': code})), 200);
        }
        return http.Response.bytes(const [1, 2, 3], apkStatus);
      }),
    );
    addTearDown(created.dispose);
    return created;
  }

  Future<void> show(WidgetTester tester, UpdateService updates) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdateBanner(updates: updates)),
      ),
    );
  }

  testWidgets('без нової версії смужки немає', (tester) async {
    final updates = service(code: 12);
    await tester.runAsync(updates.check);
    await show(tester, updates);

    expect(find.textContaining('нова версія'), findsNothing);
    expect(find.text('Оновити'), findsNothing);
  });

  testWidgets('нова версія: номер збірки й кнопка «Оновити»', (tester) async {
    final updates = service();
    await tester.runAsync(updates.check);
    await show(tester, updates);

    expect(find.text('Є нова версія застосунку: збірка 13'), findsOneWidget);
    expect(find.text('Оновити'), findsOneWidget);
  });

  testWidgets('після натискання застосунок просить підтвердити встановлення', (tester) async {
    final updates = service();
    await tester.runAsync(updates.check);
    await show(tester, updates);

    await tester.runAsync(updates.update);
    await tester.pump();

    expect(find.text('Підтвердьте встановлення у вікні Android'), findsOneWidget);
    expect(find.text('Оновити'), findsNothing);
    expect(platform.installCalls, 1);
  });

  testWidgets('без дозволу Android смужка пояснює, що зробити', (tester) async {
    platform.allowed = false;
    final updates = service();
    await tester.runAsync(updates.check);
    await show(tester, updates);

    await tester.runAsync(updates.update);
    await tester.pump();

    expect(find.textContaining('Дозвольте цьому застосунку встановлювати оновлення'), findsOneWidget);
    expect(find.text('Оновити'), findsOneWidget);
  });

  testWidgets('помилку завантаження видно, спробу можна повторити', (tester) async {
    final updates = service(apkStatus: 500);
    await tester.runAsync(updates.check);
    await show(tester, updates);

    await tester.runAsync(updates.update);
    await tester.pump();

    expect(find.text('Не вдалося завантажити оновлення'), findsOneWidget);
    expect(find.text('Повторити'), findsOneWidget);
  });

  testWidgets('Android 12+: готове оновлення чекає згортання, «Зараз» ставить одразу', (tester) async {
    platform.silentMode = true;
    final updates = service();
    await tester.runAsync(updates.check);
    await show(tester, updates);

    await tester.runAsync(updates.update);
    await tester.pump();

    expect(find.text('Оновлення готове: встановиться, щойно ви згорнете застосунок'), findsOneWidget);
    expect(platform.onLeaveCalls, 1);

    await tester.tap(find.text('Зараз'));
    await tester.pump();
    await tester.pump();

    expect(platform.installCalls, 1);
    expect(find.text('Встановлюю оновлення: «Відбій» закриється на кілька секунд'), findsOneWidget);
  });
}
