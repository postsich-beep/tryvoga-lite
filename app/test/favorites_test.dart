import 'package:chutky/api/models.dart';
import 'package:chutky/state/settings_controller.dart';
import 'package:chutky/ui/map_screen.dart';
import 'package:chutky/ui/place_screen.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

const lviv = FavoritePlace(
  oblastUid: '27',
  placeId: 'lviv',
  name: 'Львів',
  raionUid: '90',
  hromadaUid: '845',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('«Мої міста» зберігаються між запусками', () async {
    final first = SettingsController();
    await first.load();
    expect(first.favorites, isEmpty);

    expect(await first.toggleFavorite(lviv), isTrue);
    expect(first.isFavorite('27', 'lviv'), isTrue);

    final second = SettingsController();
    await second.load();
    expect(second.favorites.single.name, 'Львів');
    expect(second.favorites.single.hromadaUid, '845');

    await second.toggleFavorite(lviv);
    expect(second.isFavorite('27', 'lviv'), isFalse);
  });

  test('не більше восьми міст', () async {
    final settings = SettingsController();
    await settings.load();
    for (var i = 0; i < SettingsController.maxFavorites; i++) {
      expect(await settings.toggleFavorite(FavoritePlace(oblastUid: '27', placeId: 'p$i', name: 'М$i')), isTrue);
    }
    expect(await settings.toggleFavorite(lviv), isFalse);
    expect(settings.favorites, hasLength(SettingsController.maxFavorites));
  });

  test('пошкоджений запис не заважає решті міст', () async {
    SharedPreferences.setMockInitialValues({
      'favorite_places': ['не json', '{"oblast":"27","place":"lviv","name":"Львів"}'],
    });
    final settings = SettingsController();
    await settings.load();
    expect(settings.favorites.single.placeId, 'lviv');
  });

  group('статус міста на головному екрані', () {
    MapStatus mapWith(List<Map<String, dynamic>> areas, {String lvivStatus = 'partial'}) {
      final json = mapJson();
      (json['oblasts'] as List).first['status'] = lvivStatus;
      json['areas'] = areas;
      return MapStatus.fromJson(json);
    }

    Map<String, dynamic> area(String uid, String type, String level) => {
      'uid': uid,
      'title': 't',
      'type': type,
      'oblast_uid': '27',
      'raion': null,
      'alert_level': level,
      'alert_types': ['air_raid'],
      'started_at': '2026-11-24T16:53:38Z',
    };

    test('тривога в громаді міста', () {
      expect(favoriteLevel(mapWith([area('845', 'hromada', 'red')]), lviv), 'red');
    });

    test('жовтий рівень у районі міста', () {
      expect(favoriteLevel(mapWith([area('90', 'raion', 'yellow')]), lviv), 'yellow');
    });

    test('тривога в іншій громаді не стосується міста', () {
      expect(favoriteLevel(mapWith([area('867', 'hromada', 'red')]), lviv), isNull);
    });

    test('місто без громади й району: тривога в районі — «невідомо», а не «немає»', () {
      const noIds = FavoritePlace(oblastUid: '27', placeId: 'yuzhne', name: 'Южне');
      expect(favoriteLevel(mapWith([area('90', 'raion', 'red')]), noIds), 'unknown');
      expect(favoriteLevel(mapWith([area('845', 'hromada', 'red')]), noIds), 'unknown');
    });

    test('місто без громади: тривога на всю область усе одно видна', () {
      const noIds = FavoritePlace(oblastUid: '27', placeId: 'yuzhne', name: 'Южне');
      expect(favoriteLevel(mapWith([area('27', 'oblast', 'red')]), noIds), 'red');
    });

    test('місто без громади: тривог в області немає — тривоги немає', () {
      const noIds = FavoritePlace(oblastUid: '27', placeId: 'yuzhne', name: 'Южне');
      expect(favoriteLevel(mapWith([], lvivStatus: 'none'), noIds), isNull);
    });

    test('тривога невідомого типу місцевості: «невідомо», а не «немає»', () {
      expect(favoriteLevel(mapWith([area('5000', 'village', 'red')]), lviv), 'unknown');
    });

    test('без даних про область статус невідомий', () {
      const sevastopol = FavoritePlace(oblastUid: '30', placeId: 's', name: 'Севастополь');
      expect(favoriteLevel(MapStatus.fromJson(mapJson()), sevastopol), 'unknown');
    });
  });

  testWidgets('зірочка на екрані міста додає місто на головний екран', (tester) async {
    final settings = SettingsController();
    await settings.load();
    final places = RegionPlaces.fromJson(placesJson());
    final api = FakeApi(
      status: RegionStatus.fromJson(quietJson()),
      places: places,
      map: MapStatus.fromJson(mapJson()),
    );
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: MapScreen(
          api: api,
          settings: settings,
          geo: testGeo(),
          clock: () => testNow,
          openLink: (_) async {},
          feedBuilder: (channel) => Text('стрічка ${channel.id}'),
          oblastGeoLoader: loadTestOblastGeo,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(FavoritesBar), findsNothing);

    // Головний екран → Львівщина → Львів → зірочка.
    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    // Місто відкривається натисканням на його громаду на карті області.
    await tester.tapAt(hromadaCenter(tester, 'Львівська міська громада'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaceScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Додати до «Моїх міст»'));
    await tester.pump();
    expect(settings.isFavorite('27', 'lviv'), isTrue);
    expect(find.byTooltip('Прибрати з «Моїх міст»'), findsOneWidget);

    // Назад на головний: місто в рядку «Моїх міст».
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesBar), findsOneWidget);

    // Одне натискання — і відкрито екран міста.
    await tester.tap(find.byKey(const Key('favorite-27-lviv')));
    await tester.pumpAndSettle();
    expect(find.byType(PlaceScreen), findsOneWidget);
    expect(find.text('Що кажуть у місті'), findsOneWidget);
  });
}
