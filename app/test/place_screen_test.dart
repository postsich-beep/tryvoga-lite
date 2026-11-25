import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/region_screen.dart';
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
          oblastGeoLoader: loadTestOblastGeo,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  FakeApi apiWith({Map<String, dynamic>? status, Map<String, dynamic>? places}) {
    return FakeApi(
      status: RegionStatus.fromJson(status ?? quietJson()),
      channels: Channel.listFromJson(channelsJson()),
      places: RegionPlaces.fromJson(places ?? placesJson()),
    );
  }

  Future<void> openCity(WidgetTester tester, String name) async {
    await tester.ensureVisible(find.text(name));
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  testWidgets('екран області показує міста, обласний центр перший', (tester) async {
    await show(tester, apiWith());

    expect(find.text('Міста'), findsOneWidget);
    final names = tester
        .widgetList<ListTile>(find.byType(PlaceTile).evaluate().isEmpty
            ? find.byType(ListTile)
            : find.descendant(of: find.byType(PlaceTile), matching: find.byType(ListTile)))
        .map((tile) => (tile.title! as Text).data)
        .toList();
    expect(names, ['Львів', 'Борислав', 'Східниця']);
    expect(find.text('обласний центр · 2 канали'), findsOneWidget);
    expect(find.text('1 канал'), findsOneWidget);
    expect(find.text('канали області'), findsOneWidget);
    // Канали області тепер із бази: окремо обласні й загальнонаціональні.
    expect(find.text('Що пишуть канали'), findsNothing);
    expect(find.text('Канали області'), findsOneWidget);
    expect(find.text('Вся Україна'), findsOneWidget);
    expect(find.text('Львівська ОВА'), findsOneWidget);
    expect(find.text('Николаевский Ванёк'), findsOneWidget);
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

  testWidgets('екран міста: офіційні першими, далі канали міста, області й країни', (tester) async {
    await show(tester, apiWith());
    await openCity(tester, 'Львів');

    expect(find.text('Львівська область · Львівський район'), findsOneWidget);
    expect(find.text('У громаді міста тривоги немає'), findsOneWidget);
    expect(find.text('Офіційно'), findsOneWidget);
    expect(find.text('Що кажуть у місті'), findsOneWidget);
    expect(find.text('Що кажуть в області'), findsOneWidget);
    expect(find.text('Вся Україна'), findsOneWidget);
    expect(find.text('Сайти: влада й медіа'), findsOneWidget);

    final titles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title! as Text).data)
        .toList();
    expect(titles, [
      'Львівська міська рада',
      'Львівська ОВА',
      'Типовий Львів',
      'Львівич',
      'Николаевский Ванёк',
      'Львівська міська рада',
      'Суспільне Львів',
    ]);
    expect(find.text('Офіційний канал'), findsNWidgets(2));
    expect(find.text('243 тис. підписників'), findsOneWidget);
  });

  testWidgets('канал міста відкривається у вікні стрічки', (tester) async {
    await show(tester, apiWith());
    await openCity(tester, 'Львів');

    await tester.tap(find.text('Типовий Львів'));
    await tester.pumpAndSettle();

    expect(find.text('стрічка lvivtp'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('сайт відкривається в браузері', (tester) async {
    await show(tester, apiWith());
    await openCity(tester, 'Львів');

    await tester.ensureVisible(find.text('Суспільне Львів'));
    await tester.tap(find.text('Суспільне Львів'));
    await tester.pump();

    expect(opened, ['https://suspilne.media/lviv/']);
  });

  testWidgets('місто без своїх каналів пояснює, що нижче канали області', (tester) async {
    await show(tester, apiWith());
    await openCity(tester, 'Східниця');

    expect(find.textContaining('Окремих каналів міста в базі ще немає'), findsOneWidget);
    expect(find.text('Львівич'), findsOneWidget);
  });

  testWidgets('тривога в громаді міста: червона картка й крапка в переліку', (tester) async {
    final status = partialJson()
      ..['alert_level'] = 'red'
      ..['alerts'] = [
        alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
      ];
    await show(tester, apiWith(status: status));

    expect(find.byKey(const Key('place-alert-boryslav')), findsOneWidget);
    expect(find.byKey(const Key('place-alert-lviv')), findsNothing);

    await openCity(tester, 'Борислав');

    expect(find.text('Повітряна тривога'), findsOneWidget);
    expect(find.text('У громаді міста'), findsOneWidget);
  });

  testWidgets('без громади міста й з тривогою в області застосунок не вгадує', (tester) async {
    final status = partialJson()
      ..['alerts'] = [
        alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
      ];
    await show(tester, apiWith(status: status));
    // У переліку — порожнє коло «статус невідомий», а не порожнє місце, як у спокійних міст.
    expect(find.byKey(const Key('place-unknown-skhidnytsia')), findsOneWidget);
    expect(find.byKey(const Key('place-unknown-lviv')), findsNothing);

    await openCity(tester, 'Східниця');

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
    await show(tester, apiWith(places: json));
    await openCity(tester, 'Львів');

    expect(find.text('Львівич'), findsOneWidget);
  });

  testWidgets('довгий перелік міст: кнопка «Усі міста» і пошук', (tester) async {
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
    await show(tester, apiWith(places: json));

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

  testWidgets('«Показати ще» розгортає канали області', (tester) async {
    final json = placesJson();
    final oblast = (json['oblast'] as Map<String, dynamic>)['channels'] as List<Object?>;
    for (var i = 0; i < 4; i++) {
      oblast.add(channelJson('oblast_extra_$i', scope: 'region', title: 'Обласний $i'));
    }
    await show(tester, apiWith(places: json));
    await openCity(tester, 'Борислав');

    expect(find.text('Показати ще 2'), findsOneWidget);
    expect(find.text('Обласний 3'), findsNothing);
    await tester.ensureVisible(find.text('Показати ще 2'));
    await tester.tap(find.text('Показати ще 2'));
    await tester.pumpAndSettle();
    expect(find.text('Обласний 3'), findsOneWidget);
  });

  testWidgets('довгий перелік офіційних каналів згорнуто до чотирьох', (tester) async {
    final json = placesJson();
    final oblast = (json['oblast'] as Map<String, dynamic>)['channels'] as List<Object?>;
    for (var i = 0; i < 4; i++) {
      oblast.add(channelJson('official_$i', kind: 'official', scope: 'region',
          category: 'official', title: 'Офіційний $i'));
    }
    await show(tester, apiWith(places: json));
    await openCity(tester, 'Львів');

    expect(find.text('Офіційний 3'), findsNothing);
    await tester.ensureVisible(find.text('Показати ще 2'));
    await tester.tap(find.text('Показати ще 2'));
    await tester.pumpAndSettle();
    expect(find.text('Офіційний 3'), findsOneWidget);
  });
}
