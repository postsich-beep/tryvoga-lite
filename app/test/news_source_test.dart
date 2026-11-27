import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/models.dart';
import 'package:chutky/news/news_source.dart';
import 'package:chutky/news/telegram_posts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

/// Сторінка каналу з дописами: номер, хвилина й текст.
String page(String channel, List<(int, int, String)> posts) {
  final items = [
    for (final (number, minute, text) in posts)
      '<div class="tgme_widget_message js-widget_message" data-post="$channel/$number">'
          '<div class="tgme_widget_message_text js-message_text">$text</div>'
          '<a class="tgme_widget_message_date" href="https://t.me/$channel/$number">'
          '<time datetime="2026-11-24T16:${minute.toString().padLeft(2, '0')}:00+00:00"></time></a>'
          '</div>',
  ];
  return '<html><body><section>${items.join()}</section></body></html>';
}

Channel channel(String id) {
  return Channel.fromJson(channelJson(id, scope: 'region', title: 'Канал $id'));
}

void main() {
  test('топ — найсвіжіші дописи всіх каналів, без повторів і реклами', () async {
    final pages = {
      'alpha': page('alpha', [
        (1, 10, 'Перекрили міст через ремонт'),
        (2, 30, 'Нові графіки світла<br/>Черга 2: 14:00–18:00'),
        (3, 40, '#реклама Найкращі вікна міста'),
      ]),
      'beta': page('beta', [
        (7, 20, 'Перекрили міст через ремонт!'),
        (8, 35, 'Відкрили новий пункт незламності'),
      ]),
    };
    final requests = <String>[];
    final news = TelegramNews(
      clock: () => testNow,
      client: MockClient((request) async {
        requests.add(request.url.toString());
        final id = request.url.pathSegments.last;
        final body = pages[id];
        return body == null ? http.Response('', 404) : http.Response.bytes(utf8.encode(body), 200);
      }),
    );

    final digest = await news.latest([channel('alpha'), channel('beta'), channel('gamma')]);

    expect(requests, [
      'https://t.me/s/alpha',
      'https://t.me/s/beta',
      'https://t.me/s/gamma',
    ]);
    // «Перекрили міст» в обох каналах — одна новина, найсвіжіша; реклами немає.
    expect(digest.posts.map((p) => p.id), ['beta/8', 'alpha/2', 'beta/7']);
    expect(digest.posts[1].headline, 'Нові графіки світла');
    expect(digest.channels, 3);
    expect(digest.failed.map((c) => c.id), ['gamma']);
    expect(digest.allFailed, isFalse);

    // Повторне відкриття не завантажує сторінки знову; «оновити» — завантажує.
    await news.latest([channel('alpha'), channel('beta'), channel('gamma')]);
    expect(requests, hasLength(3));
    await news.latest([channel('alpha'), channel('beta'), channel('gamma')], force: true);
    expect(requests, hasLength(6));
  });

  test('не більше шести новин від одного каналу, у топі — двадцять', () {
    List<TelegramPost> many(String id, int count) {
      return parseTelegramPage(
        page(id, [for (var i = 0; i < count; i++) (i, i, 'Новина $id номер $i')]),
        channel(id),
      );
    }

    final top = mergeNews([many('a', 30), many('b', 30), many('c', 30), many('d', 30)]);
    expect(top, hasLength(newsTopSize));
    for (final id in ['a', 'b', 'c', 'd']) {
      expect(top.where((p) => p.channel.id == id).length, lessThanOrEqualTo(newsPerChannel));
    }
    for (var i = 1; i < top.length; i++) {
      expect(top[i - 1].date.isBefore(top[i].date), isFalse);
    }
  });

  test('жоден канал не відповів — новин немає, збереженого теж', () async {
    var calls = 0;
    final news = TelegramNews(
      clock: () => testNow,
      client: MockClient((request) async {
        calls++;
        throw const SocketException('немає мережі');
      }),
    );
    final digest = await news.latest([channel('alpha')]);
    expect(digest.allFailed, isTrue);
    expect(digest.posts, isEmpty);
    await news.latest([channel('alpha')]);
    expect(calls, 2);
  });
}
