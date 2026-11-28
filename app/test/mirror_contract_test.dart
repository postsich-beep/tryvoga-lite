import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/client.dart';
import 'package:chutky/api/mirror.dart';
import 'package:chutky/api/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Контракт: застосунок розбирає дзеркало siren.pp.ua так само, як сервер.
///
/// Очікувані відповіді (expected_*.json) згенерував сам код сервера на ті самі знімки:
/// tools/alerts/build_app_data.py. Якщо змінився сервер — перезапустити скрипт;
/// якщо тест падає без змін сервера — розбір у застосунку розійшовся з сервером.
void main() {
  Object? read(String path) => jsonDecode(File(path).readAsStringSync());

  final tree = MirrorTree.fromJson(read('assets/alerts/regions.json'));

  // Час у відповідях порівнюється як момент: сервер пише «17:28:00Z», застосунок
  // — «17:28:00.000Z».
  final isoTime = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d');
  Object? normalize(Object? value) {
    if (value is String && isoTime.hasMatch(value)) {
      return DateTime.parse(value).toUtc().microsecondsSinceEpoch;
    }
    if (value is Map) {
      return {for (final e in value.entries) e.key: normalize(e.value)};
    }
    if (value is List) {
      return [for (final item in value) normalize(item)];
    }
    return value;
  }

  for (final scenario in ['real', 'synthetic']) {
    group('знімок $scenario', () {
      final expected = read('test/fixtures/mirror/expected_$scenario.json')! as Map<String, dynamic>;
      final now = DateTime.parse(expected['now'] as String);
      // Синтетичний знімок містить регіон, якого немає в дереві: у застосунку така
      // відповідь — помилка (див. тест нижче), а тут звіряється решта розбору.
      final snapshot = MirrorSnapshot.parse(
        read('test/fixtures/mirror/alerts_$scenario.json'),
        tree,
        checkedAt: now,
        strictRegions: false,
      );

      test('карта України така сама, як у сервера', () {
        expect(normalize(snapshot.mapJson()), normalize(expected['map']));
        // І застосунок її розбирає.
        expect(MapStatus.fromJson(snapshot.mapJson()).oblasts, hasLength(27));
      });

      final regions = expected['regions'] as Map<String, dynamic>;
      for (final MapEntry(key: uid, value: answer) in regions.entries) {
        test('область $uid така сама, як у сервера', () {
          final error = (answer as Map<String, dynamic>)['error'];
          if (error == 'region_not_covered') {
            expect(
              () => snapshot.regionJson(uid),
              throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.notCovered)),
            );
            return;
          }
          expect(error, isNull);
          expect(normalize(snapshot.regionJson(uid)), normalize(answer));
          RegionStatus.fromJson(snapshot.regionJson(uid));
        });
      }
    });
  }

  test('несподіваний формат — помилка, а не «тривог немає»', () {
    final now = DateTime.utc(2026, 11, 24);
    for (final payload in <Object?>[
      {'alerts': <Object>[]},
      [
        {'regionId': '27'},
      ],
      [
        {
          'regionId': '27',
          'activeAlerts': ['не об\'єкт'],
        },
      ],
      null,
    ]) {
      expect(
        () => MirrorSnapshot.parse(payload, tree, checkedAt: now),
        throwsA(isA<ApiException>()),
        reason: '$payload',
      );
    }
  });

  test('регіон, якого немає в дереві, — помилка, а не «тривог немає» в області', () {
    final now = DateTime.utc(2026, 11, 24);
    final payload = read('test/fixtures/mirror/alerts_synthetic.json');
    expect(
      () => MirrorSnapshot.parse(payload, tree, checkedAt: now),
      throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.badResponse)),
    );
    // Справжній знімок — лише відомі регіони: розбирається.
    MirrorSnapshot.parse(read('test/fixtures/mirror/alerts_real.json'), tree, checkedAt: now);
  });

  test('згадки про ППО не показуються', () {
    expect(safeText('Працює ППО'), isNull);
    expect(safeText('ппо працює'), isNull);
    expect(safeText('Протиповітряна оборона'), isNull);
    expect(safeText('Обстріл'), 'Обстріл');
    expect(safeText('ПППОО'), 'ПППОО');
    expect(safeText(''), isNull);
  });
}
