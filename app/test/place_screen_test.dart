import 'package:chutky/api/models.dart';
import 'package:chutky/geo/oblast_geo.dart';
import 'package:chutky/news/news_source.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/channel_feed.dart';
import 'package:chutky/ui/news_card.dart';
import 'package:chutky/ui/oblast_map.dart';
import 'package:chutky/ui/oblast_map_page.dart';
import 'package:chutky/ui/place_screen.dart';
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
    String? initialPlaceId,
    OblastGeoLoader oblastGeoLoader = loadTestOblastGeo,
    NewsSource? news,
  }) async {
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
          oblastGeoLoader: oblastGeoLoader,
          news: news ?? FakeNews(),
          initialPlaceId: initialPlaceId,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    if (initialPlaceId != null) {
      await tester.pumpAndSettle();
    }
  }

  FakeApi apiWith({Map<String, dynamic>? status, Map<String, dynamic>? places}) {
    return FakeApi(
      status: RegionStatus.fromJson(status ?? quietJson()),
      channels: Channel.listFromJson(channelsJson()),
      places: RegionPlaces.fromJson(places ?? placesJson()),
    );
  }

  testWidgets('екран області: без переліку міст, неофіційні вгорі, офіційні внизу', (tester) async {
    await show(tester, apiWith());

    // Міста й села відкриваються з карти області: окремий перелік не потрібен.
    expect(find.text('Міста'), findsNothing);
    expect(find.byType(OblastMap), findsOneWidget);
    expect(find.text('Що пишуть канали'), findsNothing);
    expect(find.text('Що кажуть в області'), findsOneWidget);
    expect(find.text('Вся Україна'), findsOneWidget);
    expect(find.text('Офіційні новини'), findsOneWidget);
    expect(find.text('Львівич'), findsOneWidget);
    expect(find.text('Николаевский Ванёк'), findsOneWidget);
    expect(find.text('Львівська ОВА'), findsOneWidget);
    double top(Key key) => tester.getTopLeft(find.byKey(key)).dy;
    expect(top(const Key('region-unofficial')), lessThan(top(const Key('region-official'))));
    expect(
      tester.getTopLeft(find.text('Вся Україна')).dy,
      lessThan(top(const Key('region-official'))),
    );
  });

  testWidgets('натискання на громаду міста відкриває екран цього міста', (tester) async {
    await show(tester, apiWith());

    await tester.tapAt(hromadaCenter(tester, 'Львівська міська громада'));
    await tester.pumpAndSettle();

    expect(find.byType(PlaceScreen), findsOneWidget);
    expect(find.text('Що кажуть у місті'), findsOneWidget);
    expect(find.text('Типовий Львів'), findsOneWidget);
  });

  testWidgets('громада без міста в базі має свій екран: статус і канали області', (tester) async {
    await show(tester, apiWith());

    await tester.tapAt(hromadaCenter(tester, 'Бібрська міська громада'));
    await tester.pumpAndSettle();

    expect(find.byType(PlaceScreen), findsOneWidget);
    expect(find.text('Бібрська міська громада'), findsOneWidget);
    expect(find.text('Львівська область · Львівський район'), findsOneWidget);
    expect(find.text('У громаді тривоги немає'), findsOneWidget);
    // Окремих каналів немає: одразу канали області, без порожнього розділу.
    expect(find.byKey(const Key('place-city-channels')), findsNothing);
    expect(find.text('Що кажуть в області'), findsOneWidget);
    expect(find.text('Львівич'), findsOneWidget);

    // Громаду можна додати до «Моїх міст» і відкрити знову з головного екрана.
    await tester.tap(find.byTooltip('Додати до «Моїх міст»'));
    await tester.pump();
    expect(settings.isFavorite('27', 'h-833'), isTrue);
  });

  testWidgets('громада з «Моїх міст» відкривається одразу', (tester) async {
    await show(tester, apiWith(), initialPlaceId: 'h-833');

    expect(find.byType(PlaceScreen), findsOneWidget);
    expect(find.text('Бібрська міська громада'), findsOneWidget);
  });

  testWidgets('тривога в районі: екран громади каже про район громади', (tester) async {
    await show(tester, apiWith(status: partialJson()));

    await tester.tapAt(hromadaCenter(tester, 'Бібрська міська громада'));
    await tester.pumpAndSettle();

    expect(find.text('Повітряна тривога'), findsOneWidget);
    expect(find.text('У районі громади: Львівський район'), findsOneWidget);
  });

  testWidgets('карта на весь екран: вибір громади й перехід на її екран', (tester) async {
    await show(tester, apiWith(status: partialJson()));

    await tester.tap(find.byKey(const Key('oblast-map-expand')));
    await tester.pumpAndSettle();
    expect(find.byType(OblastMapPage), findsOneWidget);
    expect(find.textContaining('Збільште карту'), findsOneWidget);

    await tester.tapAt(hromadaCenter(tester, 'Бориславська міська громада'));
    await tester.pump();
    expect(find.text('Бориславська міська громада'), findsOneWidget);
    expect(find.text('Тривоги немає · Дрогобицький район'), findsOneWidget);

    await tester.tap(find.byKey(const Key('oblast-map-open')));
    await tester.pumpAndSettle();
    // У базі є місто з цією громадою — відкривається екран міста.
    expect(find.byType(PlaceScreen), findsOneWidget);
    expect(find.text('Борислав новини'), findsOneWidget);
  });

  testWidgets('старий сервер без бази міст: лише перелік каналів', (tester) async {
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      channels: Channel.listFromJson(channelsJson()),
    );
    await show(tester, api);

    expect(find.text('Міста'), findsNothing);
    expect(find.text('Львівич | Новини'), findsOneWidget);
  });

  testWidgets('екран міста: неофіційні канали міста, області й країни, офіційні внизу', (
    tester,
  ) async {
    await show(tester, apiWith(), initialPlaceId: 'lviv');

    expect(find.text('Львівська область · Львівський район'), findsOneWidget);
    expect(find.text('У громаді міста тривоги немає'), findsOneWidget);
    expect(find.text('Що кажуть у місті'), findsOneWidget);
    expect(find.text('Що кажуть в області'), findsOneWidget);
    expect(find.text('Вся Україна'), findsOneWidget);
    expect(find.text('Офіційні новини'), findsOneWidget);
    // Посилань назовні немає: сайти не показуються.
    expect(find.text('Сайти: влада й медіа'), findsNothing);

    final titles = tester
        .widgetList<ChannelRow>(find.byType(ChannelRow))
        .map((row) => row.channel.title)
        .toList();
    expect(titles, [
      'Типовий Львів',
      'Львівич',
      'Николаевский Ванёк',
      'Львівська міська рада',
      'Львівська ОВА',
    ]);
    expect(find.text('Офіційний канал'), findsNWidgets(2));
    expect(find.text('243 тис. підписників'), findsOneWidget);
  });

  testWidgets('канал міста відкривається у вікні стрічки', (tester) async {
    await show(tester, apiWith(), initialPlaceId: 'lviv');

    await tester.tap(find.text('Типовий Львів'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка lvivtp'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('екран міста не веде назовні: сайтів немає', (tester) async {
    await show(tester, apiWith(), initialPlaceId: 'lviv');

    expect(find.text('Суспільне Львів'), findsNothing);
    expect(opened, isEmpty);
  });

  testWidgets('місто без своїх каналів пояснює, що нижче канали області', (tester) async {
    await show(tester, apiWith(), initialPlaceId: 'skhidnytsia');

    expect(find.textContaining('Окремих каналів міста в базі ще немає'), findsOneWidget);
    expect(find.text('Львівич'), findsOneWidget);
  });

  testWidgets('тривога в громаді міста: червона картка', (tester) async {
    final status = partialJson()
      ..['alert_level'] = 'red'
      ..['alerts'] = [
        alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
      ];
    await show(tester, apiWith(status: status), initialPlaceId: 'boryslav');

    expect(find.text('Повітряна тривога'), findsOneWidget);
    expect(find.text('У громаді міста'), findsOneWidget);
  });

  testWidgets('без громади міста й з тривогою в області застосунок не вгадує', (tester) async {
    final status = partialJson()
      ..['alerts'] = [
        alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
      ];
    await show(tester, apiWith(status: status), initialPlaceId: 'skhidnytsia');

    expect(find.text('Тривога в частині області'), findsOneWidget);
    expect(find.textContaining('застосунок не знає'), findsOneWidget);
    expect(find.textContaining('тривоги немає'), findsNothing);
    // Значок «не знаю», а не галочка «спокійно».
    expect(find.byKey(const Key('place-status-unknown')), findsOneWidget);
    expect(find.byKey(const Key('place-status-quiet')), findsNothing);
  });

  testWidgets('канал, що є і в місті, і в області, показано один раз', (tester) async {
    final json = placesJson();
    final lvivJson = (json['places'] as List).first as Map<String, dynamic>;
    lvivJson['channels'] = [
      ...lvivJson['channels'] as List,
      channelJson('lvivych_news', subscribers: 464000, title: 'Львівич'),
    ];
    await show(tester, apiWith(places: json), initialPlaceId: 'lviv');

    expect(find.text('Львівич'), findsOneWidget);
  });

  testWidgets('без карти громад — перелік міст: кнопка «Усі міста» і пошук', (tester) async {
    final json = placesJson();
    final list = json['places'] as List<Object?>;
    for (final name in ['Самбір', 'Стрий', 'Трускавець', 'Червоноград', 'Яворів']) {
      list.add({
        'id': name.hashCode.toUnsigned(20).toString(),
        'name': name,
        'kind': 'city',
        'raion': name == 'Стрий' ? 'Стрийський район' : 'Інший район',
        'hromada_uid': null,
        'occupied': false,
        'channels': <Object>[],
        'links': <Object>[],
      });
    }
    await show(
      tester,
      apiWith(places: json),
      oblastGeoLoader: (_) => Future.error(StateError('карти немає')),
    );
    await tester.pump();

    // Крапка біля міста з тривогою й порожнє коло для невідомого — лише в переліку.
    expect(find.text('Міста'), findsOneWidget);
    expect(find.text('Яворів'), findsNothing);
    await tester.tap(find.text('Усі міста · 8'));
    await tester.pumpAndSettle();

    expect(find.text('Яворів'), findsOneWidget);
    final inPicker = find.byType(PlacePicker);
    await tester.enterText(find.byType(TextField), 'стрийськ');
    await tester.pumpAndSettle();
    expect(find.descendant(of: inPicker, matching: find.text('Стрий')), findsOneWidget);
    expect(find.descendant(of: inPicker, matching: find.text('Яворів')), findsNothing);

    await tester.enterText(find.byType(TextField), 'ххх');
    await tester.pumpAndSettle();
    expect(find.text('Нічого не знайдено'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'стрий');
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: inPicker, matching: find.text('Стрий')));
    await tester.pumpAndSettle();
    expect(find.text('Що кажуть у місті'), findsOneWidget);
  });

  testWidgets('топ новин області: заголовки, текст по натиску, перехід у всю стрічку', (
    tester,
  ) async {
    final news = FakeNews([
      newsPost(
        'lvivych_news',
        '12',
        'У Львові відкрили ще один пункт незламності\n\nПрацює цілодобово на Городоцькій.',
        title: 'Львівич',
        hasPhoto: true,
      ),
      newsPost(
        'lvivych_news',
        '11',
        'Графік вивезення сміття на свята\nУ неділю машини не працюють.',
        title: 'Львівич',
        ago: const Duration(minutes: 40),
      ),
    ]);
    await show(tester, apiWith(), news: news);

    // Новини беруться з каналів топу області — тут це Львівич.
    expect(news.calls, 1);
    final card = find.byType(NewsCard);
    expect(find.descendant(of: card, matching: find.text('Топ новин області')), findsOneWidget);
    // Типово — найобговорюваніше за сьогоднішню добу.
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining('2 дописи з 1 каналу · найобговорюваніше сьогодні'),
      ),
      findsOneWidget,
    );
    expect(news.periods.single.$1, DateTime(testNow.toLocal().year, testNow.toLocal().month,
        testNow.toLocal().day));
    // Новини стоять вище за перелік каналів.
    expect(
      tester.getTopLeft(card).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('region-unofficial'))).dy),
    );
    // Згорнута новина — лише час, канал і заголовок.
    expect(find.text('У Львові відкрили ще один пункт незламності'), findsOneWidget);
    // Час — у поясі телефона.
    expect(find.text('${formatMoment(testNow, testNow)} · Львівич'), findsOneWidget);
    expect(find.text('Працює цілодобово на Городоцькій.'), findsNothing);

    await tester.tap(find.text('У Львові відкрили ще один пункт незламності'));
    await tester.pumpAndSettle();
    expect(find.text('Працює цілодобово на Городоцькій.'), findsOneWidget);
    expect(find.textContaining('У дописі є фото'), findsOneWidget);
    // Друга новина лишається згорнутою.
    expect(find.text('У неділю машини не працюють.'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('news-open-lvivych_news/12')));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelFeedPage), findsOneWidget);
    expect(find.text('стрічка lvivych_news'), findsOneWidget);
    expect(find.text('Telegram-канал @lvivych_news · уся стрічка'), findsOneWidget);

    await tester.tap(find.text('Повернутись'));
    await tester.pumpAndSettle();

    // Оновлення новин — завжди свіже завантаження.
    await tester.tap(find.byKey(const Key('news-refresh')));
    await tester.pumpAndSettle();
    expect(news.forced, [false, true]);
  });

  testWidgets('канали не відповіли — новин немає, але є «Спробувати ще раз»', (tester) async {
    final news = FakeNews()..fail = true;
    await show(tester, apiWith(), news: news);

    expect(find.text('Не вдалося завантажити новини. Перевірте інтернет.'), findsOneWidget);
    await tester.tap(find.text('Спробувати ще раз'));
    await tester.pumpAndSettle();
    expect(news.calls, 2);
  });

  testWidgets('топ-10 області — пронумерований компактний перелік', (tester) async {
    final json = placesJson();
    final oblast = (json['oblast'] as Map<String, dynamic>)['channels'] as List<Object?>;
    for (var i = 0; i < 11; i++) {
      oblast.add(channelJson('oblast_top_$i', scope: 'region', title: 'Обласний $i'));
    }
    await show(tester, apiWith(places: json));

    final section = find.byKey(const Key('region-unofficial'));
    expect(
      find.descendant(of: section, matching: find.text('Топ-10: що кажуть в області')),
      findsOneWidget,
    );
    for (final rank in ['1', '2', '3', '10']) {
      expect(find.descendant(of: section, matching: find.text(rank)), findsOneWidget);
    }
    // Одинадцятий — лише після «Показати ще».
    expect(find.descendant(of: section, matching: find.text('11')), findsNothing);
    expect(find.descendant(of: section, matching: find.text('Показати ще 2')), findsOneWidget);
    // Рядок компактний: назва й підпис, без великих відступів.
    final row = find.descendant(of: section, matching: find.byType(ChannelRow)).first;
    expect(tester.getSize(row).height, lessThanOrEqualTo(64));
  });

  testWidgets('«Показати ще» розгортає канали області', (tester) async {
    final json = placesJson();
    final oblast = (json['oblast'] as Map<String, dynamic>)['channels'] as List<Object?>;
    for (var i = 0; i < 6; i++) {
      oblast.add(channelJson('oblast_extra_$i', scope: 'region', title: 'Обласний $i'));
    }
    await show(tester, apiWith(places: json), initialPlaceId: 'boryslav');

    expect(find.text('Показати ще 2'), findsOneWidget);
    expect(find.text('Обласний 5'), findsNothing);
    await tester.ensureVisible(find.text('Показати ще 2'));
    await tester.tap(find.text('Показати ще 2'));
    await tester.pumpAndSettle();
    expect(find.text('Обласний 5'), findsOneWidget);
  });

  testWidgets('довгий перелік офіційних каналів згорнуто до чотирьох', (tester) async {
    final json = placesJson();
    final oblast = (json['oblast'] as Map<String, dynamic>)['channels'] as List<Object?>;
    for (var i = 0; i < 4; i++) {
      oblast.add(channelJson('official_$i', kind: 'official', scope: 'region',
          category: 'official', title: 'Офіційний $i'));
    }
    await show(tester, apiWith(places: json), initialPlaceId: 'lviv');

    expect(find.text('Офіційний 3'), findsNothing);
    await tester.ensureVisible(find.text('Показати ще 2'));
    await tester.tap(find.text('Показати ще 2'));
    await tester.pumpAndSettle();
    expect(find.text('Офіційний 3'), findsOneWidget);
  });
}
