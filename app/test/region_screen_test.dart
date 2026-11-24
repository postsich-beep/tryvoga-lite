import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/app.dart';
import 'package:chutky/ui/region_screen.dart';
import 'package:chutky/ui/texts.dart';
import 'package:chutky/ui/theme.dart';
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
    // Високий екран, щоб уся сторінка була побудована одразу.
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: RegionScreen(
          api: api,
          settings: settings,
          regionUid: '27',
          clock: () => testNow,
          openLink: (url) async => opened.add(url),
          feedBuilder: (channel) => Text('стрічка ${channel.id}'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('тривог немає', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(quietJson())));

    expect(find.text('Львівська область'), findsOneWidget);
    expect(find.text('Тривог немає'), findsOneWidget);
    expect(find.text('Де саме'), findsNothing);
    expect(find.textContaining('застарілими'), findsNothing);
    expect(find.text(disclaimerText), findsOneWidget);
    expect(
      find.text('Джерело статусу: Повітряна тривога (дзеркало siren.pp.ua)'),
      findsOneWidget,
    );
  });

  testWidgets('тривога в частині області з рівнем і тривалістю', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(partialJson())));

    expect(find.text('Повітряна тривога'), findsOneWidget);
    expect(find.text('У частині області'), findsOneWidget);
    expect(find.text('Жовтий рівень: дронова небезпека'), findsOneWidget);
    // Початок о 16:53:38 UTC, зараз 17:43:30 UTC.
    expect(find.textContaining('триває 49 хв'), findsOneWidget);
    expect(find.text('Де саме'), findsOneWidget);
    expect(find.text('Львівський район'), findsOneWidget);
    expect(find.textContaining('Повітряна тривога · жовтий рівень'), findsOneWidget);
    expect(find.text('Тривог немає'), findsNothing);
  });

  testWidgets('тривога в усій області із загрозами джерела', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(activeWithThreatsJson())));

    expect(find.text('В усій області'), findsOneWidget);
    expect(find.textContaining('Червоний рівень: масована'), findsOneWidget);
    expect(find.text('Загрози за даними джерела'), findsOneWidget);
    expect(find.text('Балістичні ракети · червоний рівень'), findsOneWidget);
    expect(find.text('Загроза балістики'), findsOneWidget);
    expect(find.text('Примітка джерела'), findsOneWidget);
    expect(find.text('Застереження джерела'), findsOneWidget);
    expect(find.text('Джерело статусу: alerts.in.ua'), findsOneWidget);
  });

  testWidgets('без зв\'язку статус невідомий, а не «тривог немає»', (tester) async {
    await show(tester, FakeApi(error: const ApiException(ApiErrorKind.offline)));

    expect(find.text('Немає зв\'язку із сервером'), findsOneWidget);
    expect(find.textContaining('Статус тривоги невідомий'), findsOneWidget);
    expect(find.text('Тривог немає'), findsNothing);
    expect(find.text(disclaimerText), findsOneWidget);
  });

  testWidgets('застарілі дані позначено', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(quietJson(stale: true))));

    expect(find.text('Тривог немає'), findsOneWidget);
    expect(find.textContaining('Дані можуть бути застарілими'), findsOneWidget);
  });

  testWidgets('неофіційні канали сховано, доки користувач їх не ввімкне', (tester) async {
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    expect(find.text('Що пишуть канали'), findsOneWidget);
    expect(find.text('Оповіщення ЦЗ'), findsOneWidget);
    expect(find.text('Типовий Львів'), findsNothing);

    await tester.tap(find.text('Показувати неофіційні канали'));
    await tester.pump();
    await tester.pump();

    expect(settings.showUnofficialChannels, isTrue);
    expect(find.text('Типовий Львів'), findsOneWidget);
    expect(find.textContaining('Неофіційний канал.'), findsOneWidget);
  });

  testWidgets('канал відкривається у вікні всередині застосунку', (tester) async {
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    await tester.tap(find.text('Оповіщення ЦЗ'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка dczloda'), findsOneWidget);
    expect(find.text('Офіційний канал · останні 10 дописів'), findsOneWidget);
    expect(find.textContaining('а не статус тривоги. Дописи показано'), findsOneWidget);
    // Назовні застосунок не переходить.
    expect(opened, isEmpty);

    await tester.tap(find.byTooltip('Закрити'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка dczloda'), findsNothing);
    expect(find.text('Що пишуть канали'), findsOneWidget);
  });

  testWidgets('неофіційний канал у вікні позначено як неофіційний', (tester) async {
    await settings.setShowUnofficialChannels(true);
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    await tester.tap(find.text('Типовий Львів'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка lvivtp'), findsOneWidget);
    expect(find.text('Неофіційний канал · останні 10 дописів'), findsOneWidget);
  });

  testWidgets('джерело статусу відкривається за посиланням', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(quietJson())));

    await tester.tap(find.textContaining('Джерело статусу'));
    await tester.pump();

    expect(opened, ['https://siren.pp.ua']);
  });

  testWidgets('перемикач теми зберігає вибір', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(quietJson())));

    await tester.tap(find.byTooltip('Тема оформлення'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Темна тема'));
    await tester.pumpAndSettle();

    expect(settings.themeMode, ThemeMode.dark);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'dark');
  });

  testWidgets('без адреси сервера застосунок каже, що статус невідомий', (tester) async {
    await tester.pumpWidget(ChutkyApp(settings: settings, api: null));

    expect(find.textContaining('Адресу сервера не задано'), findsOneWidget);
    expect(find.textContaining('Статус тривоги невідомий'), findsOneWidget);
  });

  testWidgets('застосунок відкривається на карті з обраною темою', (tester) async {
    await settings.setThemeMode(ThemeMode.dark);
    final api = FakeApi(map: MapStatus.fromJson(mapJson()));

    await tester.pumpWidget(ChutkyApp(settings: settings, api: api, geo: testGeo()));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Станом на'), findsOneWidget);
    expect(api.mapCalls, 1);
    final context = tester.element(find.text(appName));
    expect(Theme.of(context).brightness, Brightness.dark);
  });
}
