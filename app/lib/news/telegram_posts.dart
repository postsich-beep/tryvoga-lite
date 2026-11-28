import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../api/models.dart';

/// Допис каналу, як його показує сторінка вебперегляду Telegram (t.me/s/канал).
/// Текст — без змін, лише без розмітки: жирний шрифт і посилання стають звичайним
/// текстом, переноси рядків лишаються.
class TelegramPost {
  const TelegramPost({
    required this.channel,
    required this.id,
    required this.date,
    required this.text,
    required this.url,
    this.hasPhoto = false,
    this.hasVideo = false,
    this.views,
    this.reactions = 0,
  });

  final Channel channel;

  /// «канал/номер», як у сторінці Telegram.
  final String id;

  final DateTime date;
  final String text;

  /// Адреса допису в Telegram.
  final String url;

  final bool hasPhoto;
  final bool hasVideo;

  /// Перегляди допису, як їх показує Telegram («126K» → 126000). null — не показано.
  final int? views;

  /// Сума всіх реакцій під дописом (❤, 👍, 🤬…).
  final int reactions;

  /// Номер допису в каналі: за ним сторінка підвантажує старіші (`?before=`).
  int? get number => int.tryParse(id.split('/').last);

  /// Заголовок новини — перший змістовний рядок допису, без змін.
  String get headline => headlineOf(text);

  /// Решта тексту після заголовка. Якщо заголовок обрізано, — увесь текст.
  String get body {
    final first = _firstMeaningfulLine(text);
    if (first == null || first.length > headlineLimit) {
      return text;
    }
    final index = text.indexOf(first);
    return text.substring(index + first.length).trim();
  }
}

/// Найдовший заголовок у символах; довший рядок обрізається на межі слова.
const headlineLimit = 140;

/// Рядок, у якому є хоч одна літера чи цифра: «⚡️» чи «‼️» заголовком не бувають.
final _meaningful = RegExp(r'[\p{L}\p{N}]', unicode: true);

String? _firstMeaningfulLine(String text) {
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (_meaningful.hasMatch(trimmed)) {
      return trimmed;
    }
  }
  return null;
}

/// Заголовок допису: перший рядок із літерами, обрізаний до [headlineLimit] символів.
String headlineOf(String text) {
  final first = _firstMeaningfulLine(text) ?? text.trim();
  if (first.length <= headlineLimit) {
    return first;
  }
  final cut = first.substring(0, headlineLimit);
  final space = cut.lastIndexOf(' ');
  return '${(space > headlineLimit ~/ 2 ? cut.substring(0, space) : cut).trimRight()}…';
}

/// Сторінка t.me/s/канал: дописи з текстом і куди йти по старіші.
class TelegramPage {
  const TelegramPage({required this.posts, required this.before, required this.oldest});

  factory TelegramPage.parse(String page, Channel channel) {
    final document = html.parse(page);
    final numbers = <int>[];
    DateTime? oldest;
    for (final message in document.querySelectorAll('.tgme_widget_message[data-post]')) {
      final number = int.tryParse(message.attributes['data-post']!.split('/').last);
      if (number != null) {
        numbers.add(number);
      }
      final time = DateTime.tryParse(
        message.querySelector('.tgme_widget_message_date time[datetime]')?.attributes['datetime'] ??
            '',
      );
      if (time != null && (oldest == null || time.isBefore(oldest))) {
        oldest = time;
      }
    }
    // Посилання «старіші» є, лише поки старіші дописи існують.
    final more = document.querySelector('.tme_messages_more[data-before]');
    final before = more == null
        ? null
        : int.tryParse(more.attributes['data-before']!) ??
              (numbers.isEmpty ? null : numbers.reduce((a, b) => a < b ? a : b));
    return TelegramPage(
      posts: parseTelegramDocument(document, channel),
      before: before,
      oldest: oldest,
    );
  }

  final List<TelegramPost> posts;

  /// Номер для `?before=` — найстаріший допис сторінки. null — старіших немає.
  final int? before;

  /// Час найстарішого допису на сторінці, службові теж.
  final DateTime? oldest;
}

/// Дописи зі сторінки t.me/s/канал, від старіших до новіших, як на сторінці.
/// Службові повідомлення й дописи без тексту пропускаються: заголовка в них немає.
List<TelegramPost> parseTelegramPage(String page, Channel channel) =>
    parseTelegramDocument(html.parse(page), channel);

List<TelegramPost> parseTelegramDocument(dom.Document document, Channel channel) {
  final posts = <TelegramPost>[];
  for (final message in document.querySelectorAll('.tgme_widget_message[data-post]')) {
    if (message.classes.contains('service_message')) {
      continue;
    }
    final id = message.attributes['data-post'];
    final time = message.querySelector('.tgme_widget_message_date time[datetime]');
    final date = DateTime.tryParse(time?.attributes['datetime'] ?? '');
    if (id == null || date == null) {
      continue;
    }
    // Власний текст допису, а не цитата з допису, на який він відповідає.
    final textElement = message
        .querySelectorAll('.tgme_widget_message_text.js-message_text')
        .where((element) => !_insideReply(element, message))
        .firstOrNull;
    final text = textElement == null ? '' : plainText(textElement);
    if (!_meaningful.hasMatch(text)) {
      continue;
    }
    final link = message.querySelector('a.tgme_widget_message_date')?.attributes['href'];
    posts.add(
      TelegramPost(
        channel: channel,
        id: id,
        date: date,
        text: text,
        url: link != null && link.startsWith('https://t.me/') ? link : 'https://t.me/$id',
        hasPhoto: message.querySelector('.tgme_widget_message_photo_wrap') != null,
        hasVideo:
            message.querySelector(
              '.tgme_widget_message_video_player, .tgme_widget_message_roundvideo_player',
            ) !=
            null,
        views: parseCount(message.querySelector('.tgme_widget_message_views')?.text),
        reactions: _reactions(message),
      ),
    );
  }
  return posts;
}

/// Сума реакцій: у кожній — емодзі й число після нього («❤ 207», «🙏 6.81K»).
int _reactions(dom.Element message) {
  var total = 0;
  for (final reaction in message.querySelectorAll('.tgme_widget_message_reactions .tgme_reaction')) {
    final digits = reaction.nodes.whereType<dom.Text>().map((t) => t.data).join();
    total += parseCount(digits) ?? 0;
  }
  return total;
}

/// Число так, як його пише Telegram: «207», «5.87K», «1.32M».
int? parseCount(String? text) {
  final match = RegExp(r'(\d+(?:[.,]\d+)?)\s*([KMkm])?').firstMatch(text?.trim() ?? '');
  if (match == null) {
    return null;
  }
  final number = double.parse(match.group(1)!.replaceAll(',', '.'));
  final scale = switch (match.group(2)?.toUpperCase()) {
    'K' => 1000,
    'M' => 1000000,
    _ => 1,
  };
  return (number * scale).round();
}

bool _insideReply(dom.Element element, dom.Element message) {
  for (var parent = element.parent; parent != null && parent != message; parent = parent.parent) {
    if (parent.classes.contains('tgme_widget_message_reply')) {
      return true;
    }
  }
  return false;
}

/// Текст елемента без розмітки: `<br>` стає переносом рядка, емодзі лишаються.
String plainText(dom.Element element) {
  final buffer = StringBuffer();
  void walk(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.data);
      return;
    }
    if (node is dom.Element) {
      final tag = node.localName;
      if (tag == 'br') {
        buffer.write('\n');
        return;
      }
      final block = tag == 'blockquote' || tag == 'div' || tag == 'p' || tag == 'pre';
      if (block && buffer.isNotEmpty) {
        buffer.write('\n');
      }
      for (final child in node.nodes) {
        walk(child);
      }
      if (block) {
        buffer.write('\n');
      }
    }
  }

  for (final child in element.nodes) {
    walk(child);
  }
  return buffer
      .toString()
      .replaceAll(' ', ' ')
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
