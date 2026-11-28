import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/models.dart';
import 'news_rank.dart';
import 'telegram_posts.dart';

/// Скільки новин у топі області.
const newsTopSize = 20;

/// Не більше стількох новин від одного каналу: інакше найактивніший канал
/// займе весь топ.
const newsPerChannel = 6;

/// Новини області: найсвіжіші дописи каналів, від новіших до старіших.
class NewsDigest {
  const NewsDigest({
    required this.posts,
    required this.channels,
    required this.failed,
    required this.loadedAt,
    this.scores = const {},
    this.complete = true,
  });

  final List<TelegramPost> posts;

  /// Оцінка «наскільки зачепило» для кожного допису (ідентифікатор → оцінка):
  /// 1 — як звичайний допис свого каналу. Порожньо — новини просто за часом.
  final Map<String, double> scores;

  /// Чи вдалося дійти до початку періоду в кожному каналі. Ні — Telegram віддав
  /// не всі давні дописи, і показано лише ті, що є.
  final bool complete;

  /// Скільки каналів опитано.
  final int channels;

  /// Канали, сторінку яких не вдалося завантажити.
  final List<Channel> failed;

  final DateTime loadedAt;

  /// Жоден канал не відповів.
  bool get allFailed => channels > 0 && failed.length == channels;
}

/// Звідки екран регіону бере новини. Тести підставляють власне джерело.
abstract interface class NewsSource {
  /// Найсвіжіші новини каналів. [force] — оминути збережене й завантажити знову.
  Future<NewsDigest> latest(List<Channel> channels, {bool force = false});

  /// Найобговорюваніші дописи за період [from]–[to]: перегляди й реакції порівняно
  /// зі звичними для свого каналу. Старіші сторінки підвантажуються, але не більше
  /// [maxPages] на канал.
  Future<NewsDigest> period(
    List<Channel> channels, {
    required DateTime from,
    required DateTime to,
    int maxPages = 5,
    bool force = false,
  });
}

/// Новини зі сторінок вебперегляду Telegram (t.me/s/канал). Сторінки завантажує
/// сам телефон, як браузер; сервер застосунку дописів не отримує й не зберігає.
class TelegramNews implements NewsSource {
  TelegramNews({http.Client? client, DateTime Function()? clock})
    : _client = client ?? http.Client(),
      _clock = clock ?? DateTime.now;

  /// Одне джерело на весь застосунок: збережені новини спільні для всіх екранів.
  static final TelegramNews shared = TelegramNews();

  final http.Client _client;
  final DateTime Function() _clock;

  /// Скільки триматися за завантажене: повторне відкриття області не смикає Telegram.
  static const keep = Duration(minutes: 3);

  static const timeout = Duration(seconds: 12);

  final Map<String, NewsDigest> _saved = {};

  @override
  Future<NewsDigest> latest(List<Channel> channels, {bool force = false}) async {
    final key = channels.map((channel) => channel.id).join(',');
    final saved = _saved[key];
    if (!force && saved != null && _clock().difference(saved.loadedAt) < keep) {
      return saved;
    }
    final failed = <Channel>[];
    final pages = await Future.wait([
      for (final channel in channels)
        _load(channel).then((posts) {
          if (posts == null) {
            failed.add(channel);
          }
          return posts ?? const <TelegramPost>[];
        }),
    ]);
    final digest = NewsDigest(
      posts: mergeNews(pages),
      channels: channels.length,
      failed: failed,
      loadedAt: _clock(),
    );
    if (!digest.allFailed) {
      _saved[key] = digest;
    }
    return digest;
  }

  Future<List<TelegramPost>?> _load(Channel channel) async => (await _page(channel))?.posts;

  /// Збережені дописи кожного каналу для періодів: нові сторінки додаються до старих.
  final Map<String, _Feed> _feeds = {};

  /// Скільки каналів читати одночасно, коли підвантажуються давні сторінки.
  static const parallelChannels = 4;

  @override
  Future<NewsDigest> period(
    List<Channel> channels, {
    required DateTime from,
    required DateTime to,
    int maxPages = 5,
    bool force = false,
  }) async {
    final failed = <Channel>[];
    var complete = true;
    final queue = [...channels];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final channel = queue.removeAt(0);
        final feed = await _fill(channel, from: from, maxPages: maxPages, force: force);
        if (feed == null) {
          failed.add(channel);
        } else if (!feed.reaches(from)) {
          complete = false;
        }
      }
    }

    await Future.wait([for (var i = 0; i < parallelChannels; i++) worker()]);
    final now = _clock();
    final byChannel = <String, List<TelegramPost>>{
      for (final channel in channels)
        if (_feeds[channel.id] case final feed?) channel.id: feed.posts.values.toList(),
    };
    final rated = rankByEngagement(
      byChannel,
      now,
      include: (post) => !post.date.isBefore(from) && post.date.isBefore(to),
    );
    final top = pickTop([for (final r in rated) r.post], limit: periodTopSize);
    return NewsDigest(
      posts: top,
      channels: channels.length,
      failed: failed,
      loadedAt: now,
      scores: {for (final r in rated) r.post.id: r.score},
      complete: complete,
    );
  }

  /// Дописи каналу від найновіших назад до [from], не більше [maxPages] сторінок.
  Future<_Feed?> _fill(
    Channel channel, {
    required DateTime from,
    required int maxPages,
    required bool force,
  }) async {
    final feed = _feeds[channel.id] ??= _Feed();
    final loadedAt = feed.loadedAt;
    if (force || loadedAt == null || _clock().difference(loadedAt) >= keep) {
      final newest = await _page(channel);
      if (newest == null) {
        return feed.posts.isEmpty ? null : feed;
      }
      feed.add(newest, older: false);
      feed.loadedAt = _clock();
    }
    var pages = 0;
    while (!feed.exhausted && !feed.reaches(from) && pages < maxPages) {
      final before = feed.before;
      if (before == null) {
        break;
      }
      final page = await _page(channel, before: before);
      if (page == null) {
        break;
      }
      feed.add(page, older: true);
      pages++;
    }
    return feed;
  }

  Future<TelegramPage?> _page(Channel channel, {int? before}) async {
    try {
      final url = before == null ? channel.previewUrl : '${channel.previewUrl}?before=$before';
      final response = await _client
          .get(
            Uri.parse(url),
            headers: const {
              'accept': 'text/html',
              'accept-language': 'uk,en;q=0.5',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        return null;
      }
      // Сторінки Telegram — завжди UTF-8, навіть якщо заголовок відповіді мовчить.
      return TelegramPage.parse(utf8.decode(response.bodyBytes, allowMalformed: true), channel);
    } on Exception {
      return null;
    }
  }
}

/// Скільки найобговорюваніших новин показувати за період.
const periodTopSize = 25;

/// Дописи одного каналу, зібрані з кількох сторінок.
class _Feed {
  final Map<String, TelegramPost> posts = {};

  /// Найменший номер допису, до якого дійшли: звідси — наступна старіша сторінка.
  int? before;

  /// Найдавніший момент, до якого дійшли (з усіх дописів, і службових теж).
  DateTime? oldest;

  /// Старіших дописів немає.
  bool exhausted = false;

  DateTime? loadedAt;

  bool reaches(DateTime from) {
    final oldest = this.oldest;
    return exhausted || (oldest != null && !oldest.isAfter(from));
  }

  /// [older] — сторінка `?before=`; інакше — найновіша сторінка каналу.
  void add(TelegramPage page, {required bool older}) {
    for (final post in page.posts) {
      // Свіжіша копія допису має свіжіші перегляди й реакції.
      posts[post.id] = post;
    }
    final pageBefore = page.before;
    final known = before;
    if (!older) {
      if (known == null) {
        before = pageBefore;
        exhausted = pageBefore == null;
      }
    } else if (pageBefore == null) {
      exhausted = true;
    } else if (known == null || pageBefore < known) {
      before = pageBefore;
    } else {
      // Сторінка не просунулася назад: далі йти нікуди.
      exhausted = true;
    }
    final pageOldest = page.oldest;
    if (pageOldest != null && (oldest == null || pageOldest.isBefore(oldest!))) {
      oldest = pageOldest;
    }
  }
}

/// Реклама в каналах позначена так; у топ новин вона не потрапляє.
final _advert = RegExp(
  r'#реклама|#промо|#ad\b|^реклама(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

/// Топ новин: найсвіжіші дописи всіх каналів, не більше [newsPerChannel] від каналу,
/// без реклами й без повторів (той самий заголовок у кількох каналах — одна новина).
List<TelegramPost> mergeNews(List<List<TelegramPost>> pages) {
  final all = [for (final page in pages) ...page]..sort((a, b) => b.date.compareTo(a.date));
  return pickTop(all, limit: newsTopSize);
}

/// Перші [limit] дописів у заданому порядку: без реклами, без службових повідомлень
/// про тривогу й відбій (їх видно на карті), без повторів, не більше [newsPerChannel]
/// від каналу.
List<TelegramPost> pickTop(List<TelegramPost> ordered, {required int limit}) {
  final perChannel = <String, int>{};
  final seen = <String>{};
  final top = <TelegramPost>[];
  for (final post in ordered) {
    if (_advert.hasMatch(post.text) || isAlertNotice(post)) {
      continue;
    }
    final key = post.headline.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    if (key.isEmpty || !seen.add(key)) {
      continue;
    }
    final count = perChannel[post.channel.id] ?? 0;
    if (count >= newsPerChannel) {
      continue;
    }
    perChannel[post.channel.id] = count + 1;
    top.add(post);
    if (top.length == limit) {
      break;
    }
  }
  return top;
}
