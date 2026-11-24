import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api/models.dart';

/// Скільки останніх дописів каналу показувати.
const feedPostCount = 10;

typedef FeedBuilder = Widget Function(Channel channel);

/// Чи можна відкрити адресу у вікні стрічки: лише сторінку вебперегляду цього каналу.
/// Усі інші переходи вимкнено: стрічка лишається всередині застосунку.
bool isFeedUrl(String url, Channel channel) {
  final uri = Uri.tryParse(url);
  final feed = Uri.tryParse(channel.previewUrl);
  if (uri == null || feed == null) {
    return false;
  }
  return uri.scheme == 'https' &&
      uri.host.toLowerCase() == feed.host.toLowerCase() &&
      uri.path.toLowerCase() == feed.path.toLowerCase();
}

/// Лишає на сторінці вебперегляду Telegram останні дописи, найновіший угорі,
/// і прибирає шапку, пошук та кнопки, що ведуть за межі сторінки.
/// Назви класів перевіряє workflow telegram-markup.
const feedScript =
    '''
(function () {
  var style = document.createElement('style');
  style.textContent =
    '.tgme_header,.tgme_channel_info,.tgme_right_column,.tgme_footer,' +
    '.tgme_channel_download_telegram,.tgme_channel_join_telegram,' +
    '.js-messages_more_wrap{display:none!important}' +
    'body,.tgme_main,.tgme_container{padding-top:0!important;margin-top:0!important}' +
    '.tgme_channel_history{display:flex!important;flex-direction:column-reverse!important}';
  document.head.appendChild(style);
  var more = document.querySelectorAll('.js-messages_more_wrap');
  for (var m = 0; m < more.length; m++) { more[m].remove(); }
  var posts = document.querySelectorAll('.tgme_widget_message_wrap');
  for (var i = 0; i < posts.length - $feedPostCount; i++) { posts[i].remove(); }
  // Найновіший допис угорі. Сторінка Telegram сама прокручується до кінця,
  // тому повертаємо її на початок ще кілька разів.
  var toTop = function () { window.scrollTo(0, 0); };
  toTop();
  setTimeout(toTop, 300);
  setTimeout(toTop, 1200);
})();
''';

/// Показує стрічку каналу у вікні поверх екрана.
Future<void> showChannelFeed(
  BuildContext context,
  Channel channel, {
  required FeedBuilder feedBuilder,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Жести всередині вікна належать стрічці; вікно закриває кнопка або «назад».
    enableDrag: false,
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.9,
      child: ChannelFeedSheet(channel: channel, feed: feedBuilder(channel)),
    ),
  );
}

/// Вікно стрічки: назва каналу, його тип, дописи й нагадування, що це не статус тривоги.
class ChannelFeedSheet extends StatelessWidget {
  const ChannelFeedSheet({super.key, required this.channel, required this.feed});

  final Channel channel;
  final Widget feed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final kind = channel.official ? 'Офіційний канал' : 'Неофіційний канал';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(channel.title, style: theme.textTheme.titleMedium),
                    Text('$kind · останні $feedPostCount дописів', style: muted),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Закрити',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: feed),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Text(
            'Це повідомлення каналу, а не статус тривоги. '
            'Дописи показано зі сторінки Telegram без змін.',
            style: muted,
          ),
        ),
      ],
    );
  }
}

enum _FeedState { loading, ready, failed, unavailable }

/// Дописи каналу: сторінка вебперегляду Telegram, яку завантажує сам телефон.
/// Сервер застосунку дописи не збирає й не зберігає.
class ChannelFeedView extends StatefulWidget {
  const ChannelFeedView({super.key, required this.channel});

  final Channel channel;

  @override
  State<ChannelFeedView> createState() => _ChannelFeedViewState();
}

class _ChannelFeedViewState extends State<ChannelFeedView> {
  late final WebViewController _controller;
  _FeedState _state = _FeedState.loading;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigation,
          onPageFinished: _onPageFinished,
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? true) {
              _set(_FeedState.failed);
            }
          },
        ),
      );
    _load();
  }

  void _load() {
    _set(_FeedState.loading);
    _controller.loadRequest(Uri.parse(widget.channel.previewUrl));
  }

  void _set(_FeedState state) {
    if (mounted && state != _state) {
      setState(() => _state = state);
    }
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    if (isFeedUrl(request.url, widget.channel) || request.url == 'about:blank') {
      return NavigationDecision.navigate;
    }
    // Telegram перенаправляє на іншу сторінку, якщо канал не показує дописи у вебперегляді.
    if (request.isMainFrame && _state == _FeedState.loading) {
      _set(_FeedState.unavailable);
    }
    return NavigationDecision.prevent;
  }

  Future<void> _onPageFinished(String url) async {
    try {
      await _controller.runJavaScript(feedScript);
    } on Exception {
      // Якщо сторінку не вдалося впорядкувати, вона показується як є.
    }
    if (_state == _FeedState.loading) {
      _set(_FeedState.ready);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      children: [
        WebViewWidget(controller: _controller),
        if (_state != _FeedState.ready)
          Positioned.fill(
            child: ColoredBox(
              color: theme.colorScheme.surface,
              child: Center(
                child: switch (_state) {
                  _FeedState.loading => const CircularProgressIndicator(),
                  _FeedState.failed => _Message(
                    text: 'Не вдалося завантажити дописи. Перевірте інтернет.',
                    onRetry: _load,
                  ),
                  _ => const _Message(
                    text: 'Цей канал не показує дописи поза Telegram.',
                  ),
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final onRetry = this.onRetry;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: onRetry, child: const Text('Спробувати ще раз')),
          ],
        ],
      ),
    );
  }
}
