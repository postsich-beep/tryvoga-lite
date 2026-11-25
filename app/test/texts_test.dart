import 'package:chutky/api/client.dart';
import 'package:chutky/api/models.dart';
import 'package:chutky/location/locator.dart';
import 'package:chutky/ui/texts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('назви типів тривог', () {
    expect(alertTypeLabel('air_raid'), 'Повітряна тривога');
    expect(alertTypeLabel('artillery_shelling'), 'Загроза артобстрілу');
    expect(alertTypeLabel('urban_fights'), 'Загроза вуличних боїв');
    expect(alertTypeLabel('unknown'), 'Тривога');
  });

  test('рівні та їхнє значення', () {
    expect(levelLabel('red'), 'Червоний рівень');
    expect(levelLabel('yellow'), 'Жовтий рівень');
    expect(levelLabel(null), isNull);
    expect(levelLabel('blue'), isNull);
    expect(levelMeaning('yellow'), 'дронова небезпека');
    expect(levelMeaning('red'), contains('ракетна'));
    expect(levelMeaning(null), isNull);
  });

  test('охоплення', () {
    expect(coverageLabel(Coverage.none), 'Тривог немає');
    expect(coverageLabel(Coverage.partial), 'У частині області');
    expect(coverageLabel(Coverage.active), 'В усій області');
  });

  test('тривалість', () {
    expect(formatDuration(const Duration(seconds: 40)), 'менше хвилини');
    expect(formatDuration(const Duration(minutes: 12)), '12 хв');
    expect(formatDuration(const Duration(hours: 1)), '1 год');
    expect(formatDuration(const Duration(hours: 1, minutes: 5)), '1 год 5 хв');
    expect(formatDuration(const Duration(days: 2)), '2 дн');
    expect(formatDuration(const Duration(days: 2, hours: 3, minutes: 9)), '2 дн 3 год');
  });

  test('час того самого дня без дати, іншого дня — з датою', () {
    final now = DateTime(2026, 11, 24, 19, 43);

    expect(formatMoment(DateTime(2026, 11, 24, 18, 53), now), '18:53');
    expect(formatMoment(DateTime(2026, 11, 23, 8, 5), now), '23.11 08:05');
    expect(formatMoment(DateTime(2024, 5, 20, 12, 31), now), '20.05.2024 12:31');
    expect(formatClock(DateTime(2026, 11, 24, 9, 3, 7)), '09:03:07');
  });

  test('рядок «відколи й скільки триває»', () {
    final now = DateTime(2026, 11, 24, 19, 43);

    expect(
      sinceLine(DateTime(2026, 11, 24, 18, 53), now),
      'з 18:53, триває 50 хв',
    );
    // Годинник телефона відстає: тривалість не показуємо від'ємною.
    expect(sinceLine(DateTime(2026, 11, 24, 19, 45), now), 'з 19:45');
  });

  test('кожен текст помилки прямо каже, що статус невідомий', () {
    for (final kind in ApiErrorKind.values) {
      final texts = errorTexts(kind);

      expect(texts.title, isNotEmpty);
      expect(texts.text, contains('Статус тривоги невідомий'));
    }
  });

  test('кожна невдача геолокації має пояснення, і жодне не схоже на статус тривоги', () {
    for (final failure in LocateFailure.values) {
      final text = locateFailureText(failure);

      expect(text, isNotEmpty);
      expect(text.toLowerCase(), isNot(contains('тривог')));
    }
    expect(locationNote, contains('Координати нікуди не передаються'));
  });

  test('коротка назва локації для підпису біля карти', () {
    expect(shortLocation('Львівський район'), 'Львівський район');
    expect(shortLocation('Коломацька територіальна громада'), 'Коломацька громада');
    expect(
      shortLocation('м. Богодухів та Богодухівська територіальна громада'),
      'м. Богодухів',
    );
    expect(shortLocation('м. Київ'), 'м. Київ');
  });

  test('примітки про канали кажуть, чиї це повідомлення', () {
    const channel = Channel(
      id: 'vanek_nikolaev',
      title: 'Николаевский Ванёк',
      description: 'Моніторинг',
      national: true,
      url: 'https://t.me/vanek_nikolaev',
      previewUrl: 'https://t.me/s/vanek_nikolaev',
    );

    expect(channelsNote, contains('Канали неофіційні'));
    expect(channelsNote, contains('не статус тривоги'));
    expect(
      feedNote(channel),
      startsWith('Джерело: Telegram-канал «Николаевский Ванёк» (t.me/vanek_nikolaev).'),
    );
    expect(feedNote(channel), contains('не інформація застосунку'));
  });

  test('підписники й кількість каналів з правильними відмінками', () {
    expect(subscribersLabel(243000), '243 тис. підписників');
    expect(subscribersLabel(2560000), '2,56 млн підписників');
    expect(subscribersLabel(3000000), '3 млн підписників');
    expect(subscribersLabel(1), '1 підписник');
    expect(subscribersLabel(3), '3 підписники');
    expect(subscribersLabel(11), '11 підписників');
    expect(channelCountLabel(1), '1 канал');
    expect(channelCountLabel(2), '2 канали');
    expect(channelCountLabel(5), '5 каналів');
    expect(channelCountLabel(12), '12 каналів');
    expect(channelCountLabel(21), '21 канал');
    expect(channelCountLabel(22), '22 канали');
  });
}
