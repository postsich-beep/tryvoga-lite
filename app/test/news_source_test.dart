import 'dart:convert';
import 'dart:io';

import 'package:chutky/api/models.dart';
import 'package:chutky/news/news_rank.dart';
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

  test('перегляди й реакції з розмітки Telegram', () {
    final posts = parseTelegramPage(
      ratedPage('alpha', [
        (5, testNow, 'Новина', '126K', ['207', '6.81K', '41']),
        (6, testNow, 'Ще новина', '1.32M', []),
      ]),
      channel('alpha'),
    );
    expect(posts.first.views, 126000);
    expect(posts.first.reactions, 207 + 6810 + 41);
    expect(posts.last.views, 1320000);
    expect(posts.last.reactions, 0);
    expect(parseCount('5.87K'), 5870);
    expect(parseCount('987'), 987);
    expect(parseCount(null), isNull);
  });

  test('службові повідомлення про тривогу й відбій не потрапляють у новини', () {
    TelegramPost post(String text) => newsPost('alpha', '1', text);
    for (final text in [
      '🔴 м. Запоріжжя та Запорізька територіальна громада — повітряна тривога, червоний рівень',
      '🟡 Запорізький район — повітряна тривога, жовтий рівень',
      '🟢 Відбій тривоги в Запорізькому районі',
      'Повітряна тривога!',
      'Тривога!',
      'Воздушная тревога в Николаеве',
      'Отбой тревоги',
    ]) {
      expect(isAlertNotice(post(text)), isTrue, reason: text);
    }
    for (final text in [
      'Графік вивезення сміття на свята змінено',
      'Під час тривоги в Запоріжжі пошкоджено будинок на Шевченка: '
          'загорівся дах, рятувальники працюють на місці, постраждалих немає. ' * 3,
      'Шахеди курсом на Запоріжжя',
    ]) {
      expect(isAlertNotice(post(text)), isFalse, reason: text);
    }
    final top = pickTop([
      post('🔴 Запорізький район — повітряна тривога, червоний рівень'),
      newsPost('alpha', '2', 'Відкрили пункт незламності'),
    ], limit: 20);
    expect(top.map((p) => p.headline), ['Відкрили пункт незламності']);
  });

  test('найобговорюваніше — порівняно зі звичним для свого каналу', () {
    final now = testNow;
    List<TelegramPost> channelPosts(String id, int typical, Map<int, (int, int)> special) => [
      for (var i = 0; i < 12; i++)
        newsPost(
          id,
          '$i',
          'Новина $id $i',
          ago: Duration(hours: 7 + i),
          views: special[i]?.$1 ?? typical,
          reactions: special[i]?.$2 ?? typical ~/ 100,
        ),
    ];
    // Великий канал: звично 100 тис переглядів. Малий: звично 2 тис.
    final big = channelPosts('big', 100000, {3: (90000, 700)});
    final small = channelPosts('small', 2000, {5: (9000, 300)});
    final rated = rankByEngagement({'big': big, 'small': small}, now);
    // Найвище — допис малого каналу, що набрав учетверо більше за звичне.
    expect(rated.first.post.id, 'small/5');
    // Звичайні дописи (оцінка близько 1) і слабкий допис великого каналу поріг не проходять.
    expect(rated.map((r) => r.post.id), ['small/5']);
    // Зовсім свіжий допис ще не оцінюється.
    final fresh = newsPost('small', '99', 'Щойно', views: 50000, reactions: 900);
    expect(
      rankByEngagement({'small': [...small, fresh]}, now).any((r) => r.post.id == 'small/99'),
      isFalse,
    );
  });

  test('за період гортає старіші сторінки, поки не дійде до початку', () async {
    final now = testNow;
    DateTime at(int hoursAgo) => now.subtract(Duration(hours: hoursAgo));
    final pages = {
      null: ratedPage('alpha', [
        for (var n = 30; n < 40; n++) (n, at(40 - n), 'Новина $n', '${1000 + n}', ['${n}']),
      ], before: 30),
      30: ratedPage('alpha', [
        for (var n = 20; n < 30; n++) (n, at(40 - n + 5), 'Давня новина $n', '1000', ['10']),
      ], before: 20),
      20: ratedPage('alpha', [
        for (var n = 10; n < 20; n++) (n, at(60 - n), 'Зовсім давня $n', '1000', ['10']),
      ], before: 10),
    };
    final requests = <String>[];
    final news = TelegramNews(
      clock: () => now,
      client: MockClient((request) async {
        requests.add(request.url.toString());
        final before = int.tryParse(request.url.queryParameters['before'] ?? '');
        final body = pages[before];
        return body == null ? http.Response('', 404) : http.Response.bytes(utf8.encode(body), 200);
      }),
    );

    final digest = await news.period(
      [channel('alpha')],
      from: at(20),
      to: now,
      maxPages: 5,
    );
    // Дійшли до допису, старшого за 20 годин, і зупинилися.
    expect(requests, ['https://t.me/s/alpha', 'https://t.me/s/alpha?before=30']);
    expect(digest.complete, isTrue);
    expect(digest.posts, isNotEmpty);
    expect(digest.posts.every((p) => !p.date.isBefore(at(20))), isTrue);
    expect(digest.scores.keys, containsAll(digest.posts.map((p) => p.id)));

    // Ліміт сторінок: період довший, ніж дозволено гортати, — «не повний».
    final week = await news.period([channel('alpha')], from: at(24 * 7), to: now, maxPages: 1);
    expect(week.complete, isFalse);
    expect(requests.last, 'https://t.me/s/alpha?before=20');
  });
}

/// Сторінка з переглядами, реакціями й посиланням на старіші дописи.
String ratedPage(
  String channel,
  List<(int number, DateTime date, String text, String views, List<String> reactions)> posts, {
  int? before,
}) {
  final items = [
    for (final (number, date, text, views, reactions) in posts)
      '<div class="tgme_widget_message js-widget_message" data-post="$channel/$number">'
          '<div class="tgme_widget_message_text js-message_text">$text</div>'
          '<div class="tgme_widget_message_reactions js-message_reactions">'
          '${[for (final r in reactions) '<span class="tgme_reaction"><i class="emoji"><b>❤</b></i>$r</span>'].join()}'
          '</div>'
          '<div class="tgme_widget_message_info"><span class="tgme_widget_message_views">$views</span>'
          '<a class="tgme_widget_message_date" href="https://t.me/$channel/$number">'
          '<time datetime="${date.toUtc().toIso8601String()}"></time></a></div>'
          '</div>',
  ];
  final more = before == null
      ? ''
      : '<div class="tme_messages_more_wrap"><a href="/s/$channel?before=$before" '
            'class="tme_messages_more js-messages_more" data-before="$before"></a></div>';
  return '<html><body><section>$more${items.join()}</section></body></html>';
}

