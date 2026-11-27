// Перевірка розбору справжніх сторінок Telegram для топу новин. Звичайні тести її
// пропускають; запускає workflow telegram-markup зі змінною NEWS_LIVE_CHANNELS.
// Друкує лише лічильники: тексти дописів не друкуються й не зберігаються.
import 'dart:io';

import 'package:chutky/api/models.dart';
import 'package:chutky/news/news_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final handles = (Platform.environment['NEWS_LIVE_CHANNELS'] ?? '')
      .split(RegExp(r'[\s,]+'))
      .where((handle) => handle.isNotEmpty)
      .toList();

  test(
    'сторінки каналів розбираються: дописи з текстом, часом і заголовком',
    skip: handles.isEmpty ? 'NEWS_LIVE_CHANNELS не задано' : null,
    () async {
      final channels = [
        for (final handle in handles)
          Channel(
            id: handle,
            title: handle,
            description: '',
            national: false,
            url: 'https://t.me/$handle',
            previewUrl: 'https://t.me/s/$handle',
          ),
      ];
      final news = TelegramNews();
      final digest = await news.latest(channels);
      final perChannel = <String, int>{};
      for (final post in digest.posts) {
        perChannel[post.channel.id] = (perChannel[post.channel.id] ?? 0) + 1;
        expect(post.headline, isNotEmpty);
        expect(post.headline.length, lessThanOrEqualTo(141));
        expect(post.url, startsWith('https://t.me/'));
      }
      final newest = digest.posts.isEmpty ? null : digest.posts.first.date.toUtc();
      final oldest = digest.posts.isEmpty ? null : digest.posts.last.date.toUtc();
      // ignore: avoid_print
      print(
        'NEWS каналів ${channels.length}, не відповіли ${digest.failed.length}, '
        'у топі ${digest.posts.length}, найновіший $newest, найстаріший $oldest, '
        'з фото ${digest.posts.where((p) => p.hasPhoto).length}, '
        'з відео ${digest.posts.where((p) => p.hasVideo).length}, '
        'середня довжина заголовка '
        '${digest.posts.isEmpty ? 0 : digest.posts.map((p) => p.headline.length).reduce((a, b) => a + b) ~/ digest.posts.length}, '
        'за каналами $perChannel',
      );
      expect(digest.failed.length, lessThan(channels.length));
      expect(digest.posts, isNotEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
