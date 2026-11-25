import 'package:chutky/api/models.dart';
import 'package:chutky/state/place_status.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final places = RegionPlaces.fromJson(placesJson());
  final lviv = places.places.firstWhere((p) => p.id == 'lviv');
  final skhidnytsia = places.places.firstWhere((p) => p.id == 'skhidnytsia');

  RegionStatus withAlerts(String coverage, List<Map<String, dynamic>> alerts) {
    final json = partialJson()
      ..['status'] = coverage
      ..['alerts'] = alerts;
    return RegionStatus.fromJson(json);
  }

  test('тривог в області немає — у місті теж, і це надійно', () {
    final result = placeStatus(RegionStatus.fromJson(quietJson()), skhidnytsia);

    expect(result.alert, isFalse);
    expect(result.reliable, isTrue);
    expect(result.regionHasAlerts, isFalse);
  });

  test('тривога в громаді міста', () {
    final status = withAlerts('partial', [
      alertJson(uid: '845', title: 'Львівська міська громада', type: 'hromada', level: 'yellow'),
    ]);

    final result = placeStatus(status, lviv);

    expect(result.alert, isTrue);
    expect(result.scope, PlaceAlertScope.hromada);
    expect(result.level, 'yellow');
  });

  test('тривога в іншій громаді не стосується міста', () {
    final status = withAlerts('partial', [
      alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
    ]);

    final result = placeStatus(status, lviv);

    expect(result.alert, isFalse);
    expect(result.reliable, isTrue);
    expect(result.regionHasAlerts, isTrue);
  });

  test('тривога в районі міста', () {
    final status = withAlerts('partial', [
      alertJson(uid: '90', title: 'Львівський район', type: 'raion'),
    ]);

    final result = placeStatus(status, lviv);

    expect(result.scope, PlaceAlertScope.raion);
    expect(result.level, 'red');
  });

  test('тривога на всю область або в усіх районах стосується кожного міста', () {
    final oblast = withAlerts('active', [
      alertJson(uid: '27', title: 'Львівська область', type: 'oblast'),
    ]);
    final everyRaion = withAlerts('active', [
      alertJson(uid: '91', title: 'Дрогобицький район', type: 'raion'),
    ]);

    expect(placeStatus(oblast, lviv).scope, PlaceAlertScope.oblast);
    expect(placeStatus(everyRaion, lviv).scope, PlaceAlertScope.oblast);
    expect(placeStatus(everyRaion, lviv).alerts, isNotEmpty);
  });

  test('громаду міста не встановлено, а в області тривога: «немає» не кажемо', () {
    final status = withAlerts('partial', [
      alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
    ]);

    final result = placeStatus(status, skhidnytsia);

    expect(result.alert, isFalse);
    expect(result.reliable, isFalse);
  });

  test('тривога в окремому місті області не поширюється на інші міста', () {
    final json = placesJson();
    final kharkiv = Place.fromJson({
      ...(json['places'] as List).first as Map<String, dynamic>,
      'hromada_uid': '1293',
    });
    final status = withAlerts('partial', [
      alertJson(uid: '1293', title: 'м. Харків', type: 'city'),
    ]);

    expect(placeStatus(status, kharkiv).scope, PlaceAlertScope.hromada);
    expect(placeStatus(status, lviv).alert, isFalse);
  });

  test('регіон-місто: тривога типу «city» — на весь регіон', () {
    final json = partialJson()
      ..['region'] = {'uid': '31', 'title': 'м. Київ'}
      ..['status'] = 'active'
      ..['alerts'] = [alertJson(uid: '31', title: 'м. Київ', type: 'city')];

    expect(placeStatus(RegionStatus.fromJson(json), lviv).scope, PlaceAlertScope.oblast);
  });

  test('район за ідентифікатором, а не за назвою', () {
    final renamed = withAlerts('partial', [
      alertJson(uid: '90', title: 'Перейменований район', type: 'raion'),
    ]);

    expect(placeStatus(renamed, lviv).scope, PlaceAlertScope.raion);
  });

  test('без ідентифікатора району «тривоги немає» не кажемо', () {
    final json = placesJson();
    final noRaion = Place.fromJson({
      ...(json['places'] as List).first as Map<String, dynamic>,
      'raion_uid': null,
    });
    final status = withAlerts('partial', [
      alertJson(uid: '867', title: 'Бориславська міська громада', type: 'hromada'),
    ]);

    expect(placeStatus(status, noRaion).reliable, isFalse);
  });

  test('тривога невідомого типу місцевості: «тривоги немає» сказати не можна', () {
    final status = withAlerts('partial', [
      alertJson(uid: '5000', title: 'Нова місцевість', type: 'unknown'),
    ]);

    final result = placeStatus(status, lviv);

    expect(result.alert, isFalse);
    expect(result.reliable, isFalse);
  });
}
