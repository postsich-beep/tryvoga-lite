import 'dart:io';

import 'package:chutky/api/models.dart';
import 'package:chutky/news/telegram_posts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final channel = Channel.fromJson(channelJson('test_news', scope: 'region', title: 'Тестовий'));
  final page = File('test/fixtures/telegram_page.html').readAsStringSync();
  final posts = parseTelegramPage(page, channel);

  test('службові повідомлення й дописи без тексту пропускаються', () {
    expect(posts.map((p) => p.id), ['test_news/100', 'test_news/103', 'test_news/104']);
  });

  test('текст без розмітки: переноси рядків лишаються, емодзі теж', () {
    final post = posts.first;
    expect(
      post.text,
      '⚡У Львові відкрили новий пункт незламності\n\n'
      'Працює цілодобово на вулиці Городоцькій.\nЄ генератор і Wi-Fi.',
    );
    expect(post.date, DateTime.utc(2026, 11, 24, 16, 40));
    expect(post.url, 'https://t.me/test_news/100');
    expect(post.channel.title, 'Тестовий');
    expect(post.hasPhoto, isFalse);
  });

  test('заголовок — перший рядок допису, решта — текст новини', () {
    final post = posts.first;
    expect(post.headline, '⚡У Львові відкрили новий пункт незламності');
    expect(post.body, 'Працює цілодобово на вулиці Городоцькій.\nЄ генератор і Wi-Fi.');
  });

  test('цитата з допису, на який відповідають, у текст не потрапляє', () {
    final post = posts[1];
    expect(post.text, isNot(contains('Старий допис')));
    expect(post.hasPhoto, isTrue);
  });

  test('рядок лише з емодзі заголовком не буває', () {
    final post = posts[1];
    expect(post.headline, 'Графіки відключень світла на завтра');
    expect(post.body, 'Черга 1: 08:00–12:00');
  });

  test('довгий перший рядок обрізається на межі слова, текст показується весь', () {
    final post = posts[2];
    expect(post.hasVideo, isTrue);
    expect(post.headline.length, lessThanOrEqualTo(headlineLimit + 1));
    expect(post.headline, endsWith('…'));
    expect(post.headline, startsWith('Відео з місця події: на Сихові перекрили рух'));
    expect(post.body, post.text);
  });

  test('сторінка без дописів чи зовсім інша — порожній перелік', () {
    expect(parseTelegramPage('<html><body>Not found</body></html>', channel), isEmpty);
    expect(parseTelegramPage('', channel), isEmpty);
  });
}
