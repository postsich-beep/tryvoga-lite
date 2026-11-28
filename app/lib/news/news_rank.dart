import 'dart:math' as math;

import 'telegram_posts.dart';

/// Службове повідомлення про початок чи кінець тривоги («🔴 Запорізький район —
/// повітряна тривога, червоний рівень», «🟢 Відбій тривоги»). Це вже видно за кольором
/// карти, тож у новинах воно лише заважає. Довгі дописи, де тривогу лише згадано,
/// лишаються: службові повідомлення короткі.
bool isAlertNotice(TelegramPost post) {
  final text = post.text;
  if (text.length > alertNoticeMaxLength) {
    return false;
  }
  return _alertNotice.hasMatch(text);
}

/// Найдовше службове повідомлення про тривогу, символів.
const alertNoticeMaxLength = 220;

final _alertNotice = RegExp(
  [
    r'повітрян\p{L}*\s+тривог',
    r'відбій',
    r'тривог\p{L}*\s*(?:[!.:—–-]|$)',
    r'(?:червон|жовт|зелен)\p{L}*\s+рів',
    r'рів\p{L}*\s+(?:загроз|небезпек)',
    // Російськомовні канали.
    r'воздушн\p{L}*\s+тревог',
    r'отбой',
    r'тревог\p{L}*\s*(?:[!.:—–-]|$)',
  ].join('|'),
  caseSensitive: false,
  unicode: true,
  multiLine: true,
);

/// Звичні для каналу перегляди й частка реакцій: з ними порівнюється кожен допис,
/// тож великий канал не затуляє малий.
class ChannelNorm {
  const ChannelNorm({required this.views, required this.reactionRate});

  /// Медіана переглядів «дозрілих» дописів (старших за [matureAfter]).
  final double views;

  /// Медіана частки реакцій від переглядів.
  final double reactionRate;

  /// Допис добирає більшість переглядів за кілька годин.
  static const matureAfter = Duration(hours: 6);

  static ChannelNorm of(Iterable<TelegramPost> posts, DateTime now) {
    final all = [for (final p in posts) if (p.views != null && p.views! > 0) p];
    final mature = [for (final p in all) if (now.difference(p.date) >= matureAfter) p];
    final basis = mature.length >= 5 ? mature : all;
    return ChannelNorm(
      views: _median([for (final p in basis) p.views!.toDouble()]),
      reactionRate: _median([for (final p in basis) p.reactions / p.views!]),
    );
  }
}

double _median(List<double> values) {
  if (values.isEmpty) {
    return 0;
  }
  values.sort();
  final middle = values.length ~/ 2;
  return values.length.isOdd ? values[middle] : (values[middle - 1] + values[middle]) / 2;
}

/// Наскільки допис зачепив читачів порівняно зі звичним для його каналу:
/// 1 — як зазвичай, 2 — удвічі більше. Молодий допис ще не встиг набрати перегляди,
/// тому його порівнюють з очікуваним на його вік.
double engagement(TelegramPost post, ChannelNorm norm, DateTime now) {
  final views = post.views;
  if (views == null || views <= 0 || norm.views <= 0) {
    return 0;
  }
  final hours = math.max(0, now.difference(post.date).inMinutes) / 60;
  final grown = math.max(0.1, 1 - math.exp(-hours / 3));
  final viewLift = math.min(5.0, views / (norm.views * grown));
  final rate = post.reactions / views;
  final reactionLift = norm.reactionRate > 0
      ? math.min(5.0, rate / norm.reactionRate)
      : (post.reactions > 0 ? 1.5 : 0.0);
  return 0.6 * viewLift + 0.4 * reactionLift;
}

/// Допис має бути не молодшим за це, щоб читачі встигли його оцінити.
const minRatedAge = Duration(minutes: 15);

/// Поріг «цікавого»: помітно вище за звичайний допис свого каналу (звичайний — 1).
const engagementThreshold = 1.25;

/// Допис з оцінкою.
class RatedPost {
  const RatedPost(this.post, this.score);

  final TelegramPost post;
  final double score;
}

/// Найобговорюваніші дописи: оцінка не нижча за поріг, від найвищої до нижчої.
List<RatedPost> rankByEngagement(
  Map<String, List<TelegramPost>> byChannel,
  DateTime now, {
  bool Function(TelegramPost post)? include,
}) {
  final rated = <RatedPost>[];
  for (final posts in byChannel.values) {
    final norm = ChannelNorm.of(posts, now);
    for (final post in posts) {
      if (include != null && !include(post)) {
        continue;
      }
      if (now.difference(post.date) < minRatedAge) {
        continue;
      }
      final score = engagement(post, norm, now);
      if (score >= engagementThreshold) {
        rated.add(RatedPost(post, score));
      }
    }
  }
  rated.sort((a, b) => b.score.compareTo(a.score));
  return rated;
}
