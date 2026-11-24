import 'package:chutky/api/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  test('розбирає відповідь без тривог', () {
    final status = RegionStatus.fromJson(quietJson());

    expect(status.uid, '27');
    expect(status.title, 'Львівська область');
    expect(status.coverage, Coverage.none);
    expect(status.alertLevel, isNull);
    expect(status.alerts, isEmpty);
    expect(status.source.name, 'Повітряна тривога (дзеркало siren.pp.ua)');
    expect(status.source.checkedAt, DateTime.utc(2026, 11, 24, 17, 43, 28));
    expect(status.source.stale, isFalse);
  });

  test('розбирає тривогу в районі з рівнем і часом початку', () {
    final status = RegionStatus.fromJson(partialJson());

    expect(status.coverage, Coverage.partial);
    expect(status.alertLevel, 'yellow');
    expect(status.alertTypes, ['air_raid']);
    expect(status.startedAt, DateTime.utc(2026, 11, 24, 16, 53, 38, 871, 19));
    final alert = status.alerts.single;
    expect(alert.locationUid, '90');
    expect(alert.locationTitle, 'Львівський район');
    expect(alert.locationType, 'raion');
    expect(alert.alertLevel, 'yellow');
    expect(status.threats, isEmpty);
  });

  test('розбирає перелік загроз і примітки джерела', () {
    final status = RegionStatus.fromJson(activeWithThreatsJson());

    expect(status.coverage, Coverage.active);
    final threat = status.threats.single;
    expect(threat.label, 'Балістичні ракети');
    expect(threat.level, 'red');
    expect(threat.sourceMessages, ['Загроза балістики']);
    expect(status.notes, ['Примітка джерела']);
    expect(status.disclaimer, 'Застереження джерела');
  });

  test('невідомий статус — помилка, а не «тривог немає»', () {
    final json = quietJson()..['status'] = 'something_new';

    expect(() => RegionStatus.fromJson(json), throwsFormatException);
  });

  test('зіпсована відповідь — помилка', () {
    expect(() => RegionStatus.fromJson(null), throwsFormatException);
    expect(() => RegionStatus.fromJson(<Object>[]), throwsFormatException);
    expect(() => RegionStatus.fromJson(<String, dynamic>{}), throwsFormatException);
    expect(
      () => RegionStatus.fromJson(quietJson()..remove('source')),
      throwsFormatException,
    );
    expect(
      () => RegionStatus.fromJson(quietJson()..['alerts'] = 'текст'),
      throwsFormatException,
    );
    expect(
      () => RegionStatus.fromJson(partialJson()..['started_at'] = 'не час'),
      throwsFormatException,
    );
  });

  test('розбирає перелік каналів', () {
    final channels = Channel.listFromJson(channelsJson());

    expect(channels, hasLength(2));
    expect(channels.first.title, 'Львівич | Новини');
    expect(channels.first.national, isFalse);
    expect(channels.first.url, 'https://t.me/lvivych_news');
    expect(channels.first.previewUrl, 'https://t.me/s/lvivych_news');
    expect(channels.last.id, 'vanek_nikolaev');
    expect(channels.last.national, isTrue);
  });
}
