import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/models.dart';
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
  });

  final List<TelegramPost> posts;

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

  Future<List<TelegramPost>?> _load(Channel channel) async {
    try {
      final response = await _client
          .get(
            Uri.parse(channel.previewUrl),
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
      return parseTelegramPage(utf8.decode(response.bodyBytes, allowMalformed: true), channel);
    } on Exception {
      return null;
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
  final perChannel = <String, int>{};
  final seen = <String>{};
  final top = <TelegramPost>[];
  for (final post in all) {
    if (_advert.hasMatch(post.text)) {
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
    if (top.length == newsTopSize) {
      break;
    }
  }
  return top;
}
