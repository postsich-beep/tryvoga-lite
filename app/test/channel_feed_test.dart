import 'package:chutky/api/models.dart';
import 'package:chutky/ui/channel_feed.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final channel = Channel.listFromJson(channelsJson()).first;

  test('у вікні стрічки відкривається лише сторінка цього каналу', () {
    expect(isFeedUrl('https://t.me/s/lvivych_news', channel), isTrue);
    expect(isFeedUrl('https://T.me/s/LVIVYCH_NEWS', channel), isTrue);
    expect(isFeedUrl('https://t.me/s/lvivych_news?before=120', channel), isTrue);
  });

  test('переходи за межі стрічки вимкнено', () {
    for (final url in [
      'https://t.me/lvivych_news',
      'https://t.me/s/vanek_nikolaev',
      'https://t.me/lvivych_news/123',
      'http://t.me/s/lvivych_news',
      'https://telegram.org/dl',
      'https://example.com/s/lvivych_news',
      'tg://resolve?domain=lvivych_news',
      'intent://resolve?domain=lvivych_news#Intent;scheme=tg;end',
      'не адреса',
      '',
    ]) {
      expect(isFeedUrl(url, channel), isFalse, reason: url);
    }
  });

  test('скрипт лишає задану кількість дописів і ховає кнопки переходу', () {
    expect(feedScript, contains('posts.length - $feedPostCount'));
    expect(feedScript, contains('.tgme_widget_message_wrap'));
    expect(feedScript, contains('.tgme_channel_download_telegram'));
    expect(feedScript, contains('.tgme_header'));
    expect(feedPostCount, 10);
  });
}
