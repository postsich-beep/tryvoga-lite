import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/logo.dart';
import 'package:chutky/ui/map_screen.dart';
import 'package:chutky/ui/oblast_map.dart';
import 'package:chutky/ui/texts.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  late SettingsController settings;
  late List<String> opened;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsController();
    opened = [];
  });

  Future<void> show(WidgetTester tester, FakeApi api) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: MapScreen(
          api: api,
          settings: settings,
          geo: testGeo(),
          clock: () => testNow,
          openLink: (url) async => opened.add(url),
          feedBuilder: (channel) => Text('стрічка ${channel.id}'),
          oblastGeoLoader: loadTestOblastGeo,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('карта показує час даних і кількість областей із тривогою', (tester) async {
    await show(tester, FakeApi(map: MapStatus.fromJson(mapJson())));

    expect(find.text(appName), findsOneWidget);
    expect(find.textContaining('Станом на'), findsOneWidget);
    expect(find.bySemanticsLabel('жовтий рівень: 1'), findsOneWidget);
    expect(find.bySemanticsLabel('червоний рівень: 1'), findsOneWidget);
    expect(find.text('областей із тривогою'), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Львівська'), findsOneWidget);
    expect(find.text('Київська'), findsOneWidget);
    expect(find.textContaining('Неофіційний застосунок'), findsOneWidget);
  });

  testWidgets('натискання на область відкриває її екран', (tester) async {
    final api = FakeApi(
      map: MapStatus.fromJson(mapJson()),
      status: RegionStatus.fromJson(quietJson()),
    );
    await show(tester, api);

    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(api.regionUids, ['27']);
    expect(find.text('Тривог немає'), findsOneWidget);
    expect(find.text('Львівська область'), findsOneWidget);
    expect(find.byType(OblastMap), findsOneWidget);

    // Після повернення карта знову оновлюється.
    final callsBefore = api.mapCalls;
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(FlutterMap), findsOneWidget);
    expect(api.mapCalls, callsBefore + 1);
  });

  testWidgets('без зв\'язку карта каже, що статус невідомий', (tester) async {
    await show(tester, FakeApi(mapError: const ApiException(ApiErrorKind.offline)));

    expect(find.text('Немає зв\'язку із сервером'), findsOneWidget);
    expect(find.textContaining('Статус тривоги невідомий'), findsOneWidget);
    expect(find.text('областей із тривогою'), findsNothing);
    expect(find.byType(FlutterMap), findsOneWidget);
  });

  testWidgets('застарілі дані позначено', (tester) async {
    await show(tester, FakeApi(map: MapStatus.fromJson(mapJson(stale: true))));

    expect(find.text('дані можуть бути застарілими'), findsOneWidget);
  });

  testWidgets('вікно позначень показує джерела й застереження', (tester) async {
    await show(tester, FakeApi(map: MapStatus.fromJson(mapJson())));

    await tester.tap(find.byTooltip('Позначення та джерела'));
    await tester.pumpAndSettle();

    expect(find.text('Позначення'), findsOneWidget);
    expect(find.text('Жовтий рівень: дронова небезпека'), findsOneWidget);
    expect(find.text('Статус невідомий: даних немає'), findsOneWidget);
    expect(find.text('Межі регіонів: © тестові дані'), findsOneWidget);
    expect(find.text(disclaimerText), findsOneWidget);

    await tester.tap(find.textContaining('Статус тривог:'));
    expect(opened, ['https://siren.pp.ua']);
  });

  testWidgets('у заголовку є знак застосунку, а на карті — кнопка «вся карта»', (tester) async {
    await show(tester, FakeApi(map: MapStatus.fromJson(mapJson())));

    expect(find.byType(ChutkyMark), findsOneWidget);
    await tester.tap(find.byTooltip('Показати всю карту'));
    await tester.pump();

    expect(find.byType(FlutterMap), findsOneWidget);
  });

  testWidgets('кнопка оновлення запитує дані знову', (tester) async {
    final api = FakeApi(map: MapStatus.fromJson(mapJson()));
    await show(tester, api);

    await tester.tap(find.byTooltip('Оновити'));
    await tester.pump();

    expect(api.mapCalls, 2);
  });
}
