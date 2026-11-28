import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/geo/oblast_geo.dart';
import 'package:chutky/news/news_source.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/app.dart';
import 'package:chutky/ui/channel_feed.dart';
import 'package:chutky/ui/map_palette.dart';
import 'package:chutky/ui/oblast_map.dart';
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

  Future<void> show(
    WidgetTester tester,
    FakeApi api, {
    OblastGeoLoader oblastGeoLoader = loadTestOblastGeo,
    NewsSource? news,
    double width = 411,
    DateTime Function()? clock,
  }) async {
    // Телефон завширшки 411 і дуже високий екран, щоб уся сторінка була побудована одразу.
    tester.view.physicalSize = Size(width, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: RegionScreen(
          api: api,
          settings: settings,
          regionUid: '27',
          clock: clock ?? () => testNow,
          openLink: (url) async => opened.add(url),
          feedBuilder: (channel) => Text('стрічка ${channel.id}'),
          oblastGeoLoader: oblastGeoLoader,
          news: news ?? FakeNews(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Колір громади на карті області.
  Color fillOf(WidgetTester tester, String title) {
    final paint = tester.widget<CustomPaint>(
      find.descendant(of: find.byType(OblastMap), matching: find.byType(CustomPaint)),
    );
    final painter = paint.painter! as OblastPainter;
    return painter.fill(painter.geo.hromadas.firstWhere((h) => h.title == title));
  }

  const palette = MapPalette.light;

  testWidgets('тривог немає', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(quietJson())));

    // Невелика плашка: заголовок і рядок із назвою області.
    expect(find.text('Тривог немає'), findsOneWidget);
    expect(find.textContaining('Львівська область · станом на'), findsOneWidget);
    expect(find.text('Де саме'), findsNothing);
    // Карта області є й без тривог: усі громади спокійного кольору, переліку немає.
    expect(find.byType(OblastMap), findsOneWidget);
    expect(fillOf(tester, 'Бібрська міська громада'), palette.calm);
    expect(find.byTooltip('Перелік локацій'), findsNothing);
    expect(find.textContaining('застарілими'), findsNothing);
    expect(find.text(disclaimerText), findsOneWidget);
    expect(
      find.text('Джерело статусу: Повітряна тривога (дзеркало siren.pp.ua)'),
      findsOneWidget,
    );
  });

  testWidgets('тривога в частині області з рівнем і тривалістю', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(partialJson())));

    // Невелика плашка: «Повітряна тривога · жовта», під нею область, зона й час.
    expect(find.text('Повітряна тривога · жовта'), findsOneWidget);
    expect(find.textContaining('Львівська область · у частині області'), findsOneWidget);
    // Початок о 16:53:38 UTC, зараз 17:43:30 UTC.
    expect(find.textContaining('триває 49 хв'), findsOneWidget);
    expect(find.text('Тривог немає'), findsNothing);

    // Замість переліку — карта області: громади району з тривогою жовті, решта спокійні.
    expect(find.text('Де саме'), findsNothing);
    expect(fillOf(tester, 'Бібрська міська громада'), palette.yellow);
    expect(fillOf(tester, 'Львівська міська громада'), palette.yellow);
    expect(fillOf(tester, 'Бориславська міська громада'), palette.calm);
    expect(find.text('Львівський'), findsOneWidget);
    expect(find.text('Дрогобицький'), findsOneWidget);
    // Поруч із картою назв немає: вони — у переліку за кнопкою.
    expect(find.text('Львівський район'), findsNothing);
    expect(find.textContaining('Повітряна тривога · жовтий рівень'), findsNothing);
    expect(find.textContaining('Не позначено на карті'), findsNothing);
  });

  testWidgets('перелік локацій відкривається з карти області', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(partialJson())));

    await tester.tap(find.byTooltip('Перелік локацій'));
    await tester.pumpAndSettle();

    expect(find.text('Де саме'), findsOneWidget);
    // Назва й подробиці — лише в переліку.
    expect(find.text('Львівський район'), findsOneWidget);
    expect(find.textContaining('Повітряна тривога · жовтий рівень'), findsOneWidget);
  });

  testWidgets('тривога в громаді зафарбовує лише цю громаду', (tester) async {
    final json = partialJson()
      ..['alerts'] = [
        alertJson(uid: '867', title: 'Бориславська територіальна громада', type: 'hromada'),
      ];
    await show(tester, FakeApi(status: RegionStatus.fromJson(json)));

    expect(fillOf(tester, 'Бориславська міська громада'), palette.red);
    expect(fillOf(tester, 'Східницька селищна громада'), palette.calm);
    expect(fillOf(tester, 'Бібрська міська громада'), palette.calm);
    expect(find.text('Бориславська громада'), findsNothing);
  });

  testWidgets('біля карти назв немає, усі локації — у переліку', (tester) async {
    final json = partialJson()
      ..['alerts'] = [
        for (var i = 1; i <= 12; i++)
          alertJson(uid: '${9000 + i}', title: 'Громада $i', type: 'hromada'),
      ];
    await show(tester, FakeApi(status: RegionStatus.fromJson(json)));

    expect(find.text('Громада 1'), findsNothing);

    await tester.tap(find.byTooltip('Перелік локацій'));
    await tester.pumpAndSettle();

    expect(find.text('Громада 1'), findsOneWidget);
    expect(find.text('Громада 12'), findsOneWidget);
  });

  testWidgets('на планшеті карта менша й праворуч, новини ліворуч', (tester) async {
    await show(
      tester,
      FakeApi(
        status: RegionStatus.fromJson(partialJson()),
        places: RegionPlaces.fromJson(placesJson()),
      ),
      news: FakeNews([newsPost('lvivych_news', '1', 'Свіжа новина області')]),
      width: 1280,
    );

    final side = find.byKey(const Key('region-side-map'));
    expect(side, findsOneWidget);
    expect(find.descendant(of: side, matching: find.byType(OblastMap)), findsOneWidget);
    // Колонка з картою праворуч і вужча за третину екрана.
    final box = tester.getRect(side);
    expect(box.right, greaterThan(1200));
    expect(box.width, lessThanOrEqualTo(360));
    // Новини — ліворуч від карти, на тій самій висоті.
    final news = tester.getRect(find.text('Топ новин області'));
    expect(news.right, lessThan(box.left));
    expect(news.top, lessThan(box.bottom));
    // Плашка тривоги — на всю ширину над обома колонками.
    expect(tester.getRect(find.text('Повітряна тривога · жовта')).bottom, lessThan(box.top));
  });

  testWidgets('застарілі дані: замість «тривог немає» — «статус невідомий»', (tester) async {
    var now = testNow;
    final api = FakeApi(status: RegionStatus.fromJson(quietJson()));
    await show(tester, api, clock: () => now);
    final card = find.byKey(const Key('region-status'));
    expect(find.descendant(of: card, matching: find.text('Тривог немає')), findsOneWidget);

    // Телефон пролежав у кишені: дані старші за 45 с, а нове оновлення не вдалося.
    api.error = const ApiException(ApiErrorKind.offline);
    now = testNow.add(const Duration(minutes: 3));
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();

    expect(find.descendant(of: card, matching: find.text('Тривог немає')), findsNothing);
    expect(find.descendant(of: card, matching: find.text('Статус невідомий')), findsOneWidget);
  });

  testWidgets('на телефоні карта на всю ширину під плашкою', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(partialJson())));

    expect(find.byKey(const Key('region-side-map')), findsNothing);
    expect(find.byType(OblastMap), findsOneWidget);
  });

  testWidgets('локацію, якої немає на карті, названо під картою', (tester) async {
    final json = partialJson()
      ..['alerts'] = [
        alertJson(uid: '9001', title: 'Невідома громада', type: 'hromada'),
      ];
    await show(tester, FakeApi(status: RegionStatus.fromJson(json)));

    expect(find.text('Не позначено на карті: Невідома громада'), findsOneWidget);
    expect(fillOf(tester, 'Бібрська міська громада'), palette.calm);
  });

  testWidgets('без карти області лишається перелік локацій', (tester) async {
    await show(
      tester,
      FakeApi(status: RegionStatus.fromJson(partialJson())),
      oblastGeoLoader: (_) => Future.error(StateError('карти немає')),
    );
    await tester.pump();

    expect(find.byType(OblastMap), findsNothing);
    expect(find.text('Де саме'), findsOneWidget);
    expect(find.text('Львівський район'), findsOneWidget);
    expect(find.textContaining('Повітряна тривога · жовтий рівень'), findsOneWidget);
  });

  testWidgets('тривога в усій області із загрозами джерела', (tester) async {
    await show(tester, FakeApi(status: RegionStatus.fromJson(activeWithThreatsJson())));

    expect(find.textContaining('· в усій області'), findsOneWidget);
    // Тривога на всю область: червоні всі громади, і та, якої джерело не знає.
    expect(fillOf(tester, 'Бібрська міська громада'), palette.red);
    expect(fillOf(tester, 'Східницька селищна громада'), palette.red);
    expect(find.textContaining('· червона'), findsOneWidget);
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

    // Сервер позначив дані застарілими: «тривог немає» вже не підтверджено.
    expect(find.text('Тривог немає'), findsNothing);
    expect(find.text('Статус невідомий'), findsOneWidget);
    expect(find.textContaining('Дані можуть бути застарілими'), findsOneWidget);
  });

  testWidgets('канали видно одразу, без перемикача й позначок', (tester) async {
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    expect(find.text('Що пишуть канали'), findsOneWidget);
    expect(find.text('Львівич | Новини'), findsOneWidget);
    expect(find.text('Николаевский Ванёк'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('Офіційний'), findsNothing);
    // Застереження лишається, але дрібним текстом під переліком.
    expect(find.text(channelsNote), findsOneWidget);
  });

  testWidgets('канал відкривається у вікні всередині застосунку', (tester) async {
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    await tester.ensureVisible(find.text('Николаевский Ванёк'));
    await tester.tap(find.text('Николаевский Ванёк'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка vanek_nikolaev'), findsOneWidget);
    // Видно, чий це канал: людина лишається в застосунку, але знає, хто пише.
    expect(find.text('Telegram-канал @vanek_nikolaev · уся стрічка'), findsOneWidget);
    // Під стрічкою названо джерело: це дописи каналу, а не застосунку.
    expect(
      find.textContaining('Джерело: Telegram-канал «Николаевский Ванёк» (t.me/vanek_nikolaev)'),
      findsOneWidget,
    );
    expect(find.textContaining('Це не інформація застосунку'), findsOneWidget);
    // Назовні застосунок не переходить.
    expect(opened, isEmpty);

    // Стрічка — на весь екран, а кнопка «Повернутись» унизу, під нею.
    expect(find.byType(ChannelFeedPage), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Повернутись')).dy,
      greaterThan(tester.getBottomLeft(find.text('стрічка vanek_nikolaev')).dy),
    );
    expect(find.byTooltip('Закрити'), findsNothing);

    await tester.tap(find.text('Повернутись'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка vanek_nikolaev'), findsNothing);
    expect(find.text('Що пишуть канали'), findsOneWidget);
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
