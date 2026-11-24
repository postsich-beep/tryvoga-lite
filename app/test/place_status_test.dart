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
      alertJson(uid: '836', title: 'Городоцька міська громада', type: 'hromada', level: 'yellow'),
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
}
