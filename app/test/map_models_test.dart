import 'package:chutky/api/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  test('розбирає дані карти', () {
    final map = MapStatus.fromJson(mapJson());

    expect(map.oblasts, hasLength(4));
    expect(map.oblast('27')?.coverage, Coverage.none);
    expect(map.oblast('14')?.coverage, Coverage.partial);
    expect(map.oblast('14')?.alertLevel, 'yellow');
    expect(map.oblast('28')?.coverage, Coverage.active);
    expect(map.area('74')?.type, 'raion');
    expect(map.area('74')?.oblastUid, '14');
    expect(map.area('28')?.alertLevel, 'red');
    expect(map.area('90'), isNull);
    expect(map.source.stale, isFalse);
  });

  test('область без даних має невідомий статус, а не «тривог немає»', () {
    final sevastopol = MapStatus.fromJson(mapJson()).oblast('30');

    expect(sevastopol, isNotNull);
    expect(sevastopol?.coverage, isNull);
  });

  test('зіпсовані дані карти — помилка', () {
    expect(() => MapStatus.fromJson(null), throwsFormatException);
    expect(() => MapStatus.fromJson(mapJson()..remove('areas')), throwsFormatException);

    final unknownStatus = mapJson();
    ((unknownStatus['oblasts'] as List<Object?>).first as Map<String, dynamic>)['status'] =
        'something_new';
    expect(() => MapStatus.fromJson(unknownStatus), throwsFormatException);

    final coveredWithoutStatus = mapJson();
    ((coveredWithoutStatus['oblasts'] as List<Object?>).first as Map<String, dynamic>)['status'] =
        null;
    expect(() => MapStatus.fromJson(coveredWithoutStatus), throwsFormatException);
  });
}
