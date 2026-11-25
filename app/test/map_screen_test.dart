import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/location/locator.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/location_dot.dart';
import 'package:chutky/ui/logo.dart';
import 'package:chutky/ui/map_palette.dart';
import 'package:chutky/ui/map_screen.dart';
import 'package:chutky/ui/oblast_map.dart';
import 'package:chutky/ui/texts.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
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

  Future<void> show(WidgetTester tester, FakeApi api, {Locator? locator}) async {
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
          locator: locator,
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
    expect(find.textContaining('Львівська область'), findsOneWidget);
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

    expect(find.byType(AppMark), findsOneWidget);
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

  group('тривога в окремій громаді', () {
    Map<String, dynamic> hromadaArea(String uid, String oblastUid, String? level) {
      return {
        'uid': uid,
        'title': 'Громада $uid',
        'type': 'hromada',
        'oblast_uid': oblastUid,
        'raion': null,
        'alert_level': level,
        'alert_types': ['air_raid'],
        'started_at': '2026-11-24T16:53:38Z',
      };
    }

    /// Фігури, зафарбовані будь-яким відтінком рівня.
    List<Polygon> polygonsOf(WidgetTester tester, List<Color> shades) {
      final layer = tester.widget<PolygonLayer>(
        find.byWidgetPredicate((widget) => widget is PolygonLayer),
      );
      return [
        for (final polygon in layer.polygons)
          if (shades.contains(polygon.color)) polygon,
      ];
    }

    testWidgets('громаду видно на карті країни її власною фігурою', (tester) async {
      final json = mapJson();
      // Бориславська громада Львівської області: червоний рівень лише в ній.
      json['areas'] = [...json['areas'] as List<Object?>, hromadaArea('867', '27', 'red')];
      await show(tester, FakeApi(map: MapStatus.fromJson(json)));

      final red = polygonsOf(tester, MapPalette.light.redShades);
      expect(red, hasLength(1));
      expect(red.single.points.first, const LatLng(48, 24));
      // Район довкола неї лишається спокійним.
      expect(polygonsOf(tester, MapPalette.light.calmShades), isNotEmpty);
    });

    testWidgets('громада не знижує рівень свого району', (tester) async {
      final json = mapJson();
      // У районі червоний рівень, у громаді цього району — жовтий.
      json['areas'] = [
        ...json['areas'] as List<Object?>,
        {...hromadaArea('90', '27', 'red'), 'type': 'raion'},
        hromadaArea('833', '27', 'yellow'),
      ];
      await show(tester, FakeApi(map: MapStatus.fromJson(json)));

      // Район і громада в ньому — обоє червоні; жовтим лишається лише Вишгородський район.
      expect(polygonsOf(tester, MapPalette.light.redShades), hasLength(2));
      expect(polygonsOf(tester, MapPalette.light.yellowShades), hasLength(1));
    });

    testWidgets('громаду, якої немає на карті області, карта країни просто не малює', (
      tester,
    ) async {
      final json = mapJson();
      json['areas'] = [...json['areas'] as List<Object?>, hromadaArea('9001', '27', 'red')];
      await show(tester, FakeApi(map: MapStatus.fromJson(json)));

      expect(polygonsOf(tester, MapPalette.light.redShades), isEmpty);
    });
  });

  testWidgets('сусідні області з тривогою різняться відтінком червоного', (tester) async {
    Map<String, dynamic> whole(String uid, String title) => {
      'uid': uid,
      'title': title,
      'type': 'oblast',
      'oblast_uid': uid,
      'raion': null,
      'alert_level': 'red',
      'alert_types': ['air_raid'],
      'started_at': '2026-11-24T16:53:38Z',
    };
    final json = mapJson();
    json['oblasts'] = [
      for (final oblast in json['oblasts'] as List<Object?>)
        if (oblast is Map<String, dynamic> && (oblast['uid'] == '27' || oblast['uid'] == '14'))
          {
            ...oblast,
            'status': 'active',
            'alert_level': 'red',
            'started_at': '2026-11-24T16:53:38Z',
          }
        else
          oblast,
    ];
    json['areas'] = [whole('27', 'Львівська область'), whole('14', 'Київська область')];
    await show(tester, FakeApi(map: MapStatus.fromJson(json)));

    final layer = tester.widget<PolygonLayer>(
      find.byWidgetPredicate((widget) => widget is PolygonLayer),
    );
    Color? fillAt(LatLng first) {
      return layer.polygons
          .firstWhere((polygon) => polygon.color != null && polygon.points.first == first)
          .color;
    }

    // Львівський район і Вишгородський район лежать по різні боки межі областей.
    final lviv = fillAt(const LatLng(48, 22));
    final kyiv = fillAt(const LatLng(48, 30));
    expect(MapPalette.light.redShades, contains(lviv));
    expect(MapPalette.light.redShades, contains(kyiv));
    expect(lviv, isNot(kyiv));
  });

  group('кнопка «Де я»', () {
    FakeApi api() => FakeApi(
      map: MapStatus.fromJson(mapJson()),
      status: RegionStatus.fromJson(quietJson()),
    );

    testWidgets('без геолокації кнопки немає', (tester) async {
      await show(tester, api());

      expect(find.byTooltip('Де я'), findsNothing);
    });

    testWidgets('відкриває область, у якій перебуває телефон', (tester) async {
      final fake = api();
      // Точка в Бібрській громаді Львівської області.
      final locator = FakeLocator(const LocateResult.found(LatLng(48.5, 23)));
      await show(tester, fake, locator: locator);

      await tester.tap(find.byTooltip('Де я'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(locator.calls, 1);
      // Серверу відома лише область: координати лишаються на телефоні.
      expect(fake.regionUids, ['27']);
      expect(find.textContaining('Львівська область'), findsOneWidget);
      expect(find.text('Ви приблизно тут: Бібрська міська громада'), findsOneWidget);
      // Позначка на карті області й у рядку під нею.
      expect(find.byType(MyLocationDot), findsNWidgets(2));

      await tester.pageBack();
      await tester.pumpAndSettle();

      // Після повернення позначка лишається на карті країни.
      expect(find.byType(MyLocationDot), findsOneWidget);
    });

    testWidgets('область, відкрита натисканням на карту, позначки не має', (tester) async {
      final fake = api();
      // Телефон у Київській області, а користувач відкриває Львівську.
      final locator = FakeLocator(const LocateResult.found(LatLng(49.5, 31)));
      await show(tester, fake, locator: locator);

      await tester.tap(find.byTooltip('Де я'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(fake.regionUids, ['14']);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(fake.regionUids, ['14', '27']);
      expect(find.byType(MyLocationDot), findsNothing);
      expect(find.textContaining('Ви приблизно тут'), findsNothing);
    });

    testWidgets('без дозволу пояснює, що область можна вибрати на карті', (tester) async {
      final fake = api();
      final locator = FakeLocator(const LocateResult.failed(LocateFailure.denied));
      await show(tester, fake, locator: locator);

      await tester.tap(find.byTooltip('Де я'));
      await tester.pump();
      await tester.pump();

      expect(find.text(locateFailureText(LocateFailure.denied)), findsOneWidget);
      expect(find.text('Налаштування'), findsNothing);
      expect(fake.regionUids, isEmpty);
      expect(find.byType(MyLocationDot), findsNothing);
    });

    testWidgets('якщо доступ заборонено, пропонує відкрити налаштування', (tester) async {
      final locator = FakeLocator(const LocateResult.failed(LocateFailure.deniedForever));
      await show(tester, api(), locator: locator);

      await tester.tap(find.byTooltip('Де я'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text(locateFailureText(LocateFailure.deniedForever)), findsOneWidget);
      await tester.tap(find.text('Налаштування'));
      await tester.pump();

      expect(locator.settingsOpened, [LocateFailure.deniedForever]);
    });

    testWidgets('місце поза картою України не відкриває жодної області', (tester) async {
      final fake = api();
      final locator = FakeLocator(const LocateResult.found(LatLng(40, 10)));
      await show(tester, fake, locator: locator);

      await tester.tap(find.byTooltip('Де я'));
      await tester.pump();
      await tester.pump();

      expect(find.text(outsideMapText), findsOneWidget);
      expect(fake.regionUids, isEmpty);
      expect(find.byType(MyLocationDot), findsNothing);
    });

    testWidgets('вікно позначень пояснює, що координати не передаються', (tester) async {
      await show(tester, api(), locator: FakeLocator(const LocateResult.failed(LocateFailure.denied)));

      await tester.tap(find.byTooltip('Позначення та джерела'));
      await tester.pumpAndSettle();

      expect(find.text(locationNote), findsOneWidget);
    });
  });
}
