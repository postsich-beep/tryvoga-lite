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

/// Дописи зі сторінки t.me/s/канал, від старіших до новіших, як на сторінці.
/// Службові повідомлення й дописи без тексту пропускаються: заголовка в них немає.
List<TelegramPost> parseTelegramPage(String page, Channel channel) {
  final document = html.parse(page);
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
      ),
    );
  }
  return posts;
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
