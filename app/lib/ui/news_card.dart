import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../news/news_source.dart';
import '../news/telegram_posts.dart';
import 'texts.dart';

/// Топ новин області: заголовки найсвіжіших дописів каналів зі списку області.
/// Натиск на заголовок розгортає текст допису; звідти — у повну стрічку каналу.
class NewsCard extends StatefulWidget {
  const NewsCard({
    super.key,
    required this.channels,
    required this.source,
    required this.onOpenChannel,
    required this.now,
  });

  /// Канали, з яких збираються новини: топ області.
  final List<Channel> channels;
  final NewsSource source;
  final ValueChanged<Channel> onOpenChannel;
  final DateTime Function() now;

  @override
  State<NewsCard> createState() => NewsCardState();
}

class NewsCardState extends State<NewsCard> {
  NewsDigest? _digest;
  bool _loading = false;
  final _expanded = <String>{};

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(NewsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    String ids(List<Channel> channels) => channels.map((c) => c.id).join(',');
    if (ids(oldWidget.channels) != ids(widget.channels)) {
      _fetch();
    }
  }

  /// Завантажити новини знову, оминаючи збережені (потягнути екран униз).
  Future<void> refresh() async {
    if (_loading) {
      return;
    }
    setState(() {});
    await _fetch(force: true);
  }

  Future<void> _fetch({bool force = false}) async {
    if (widget.channels.isEmpty) {
      return;
    }
    // Без setState: перший виклик — ще з initState.
    _loading = true;
    NewsDigest? digest;
    try {
      digest = await widget.source.latest(widget.channels, force: force);
    } on Exception {
      digest = null;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
      // Невдала спроба не стирає вже показані новини.
      if (digest != null && (!digest.allFailed || _digest == null)) {
        _digest = digest;
      } else if (digest == null && _digest == null) {
        _digest = NewsDigest(
          posts: const [],
          channels: widget.channels.length,
          failed: widget.channels,
          loadedAt: widget.now(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final digest = _digest;
    final now = widget.now();

    final Widget content;
    if (digest == null) {
      content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Expanded(child: Text('Збираю новини з каналів області…', style: muted)),
          ],
        ),
      );
    } else if (digest.allFailed) {
      content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Не вдалося завантажити новини. Перевірте інтернет.'),
            TextButton(
              onPressed: _loading ? null : refresh,
              child: const Text('Спробувати ще раз'),
            ),
          ],
        ),
      );
    } else if (digest.posts.isEmpty) {
      content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('Свіжих дописів із текстом у каналах області немає.', style: muted),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, post) in digest.posts.indexed) ...[
            if (index > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.6)),
            NewsTile(
              key: ValueKey('news-${post.id}'),
              post: post,
              now: now,
              expanded: _expanded.contains(post.id),
              onToggle: () => setState(() {
                if (!_expanded.remove(post.id)) {
                  _expanded.add(post.id);
                }
              }),
              onOpenChannel: () => widget.onOpenChannel(post.channel),
            ),
          ],
        ],
      );
    }

    final failed = digest?.failed ?? const <Channel>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Топ новин області', style: theme.textTheme.titleMedium)),
                if (_loading && digest != null)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    key: const Key('news-refresh'),
                    tooltip: 'Оновити новини',
                    onPressed: _loading ? null : refresh,
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (digest != null && digest.posts.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        newsSummaryLabel(
                          digest.posts.length,
                          digest.channels,
                          formatMoment(digest.loadedAt, now),
                        ),
                        style: muted,
                      ),
                    ),
                  content,
                  if (failed.isNotEmpty && !(digest?.allFailed ?? false))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Не відповіли: ${failed.map((c) => c.title).join(', ')}.',
                        style: muted,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(newsNote, style: muted?.copyWith(fontSize: 11)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Одна новина: час і канал, заголовок; розгорнута — текст допису й перехід
/// у стрічку каналу.
class NewsTile extends StatelessWidget {
  const NewsTile({
    super.key,
    required this.post,
    required this.now,
    required this.expanded,
    required this.onToggle,
    required this.onOpenChannel,
  });

  final TelegramPost post;
  final DateTime now;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpenChannel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final body = post.body;
    final media = [if (post.hasPhoto) 'фото', if (post.hasVideo) 'відео'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${formatMoment(post.date, now)} · ${post.channel.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        post.headline,
                        maxLines: expanded ? null : 3,
                        overflow: expanded ? null : TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: !expanded
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (body.isNotEmpty)
                        SelectableText(
                          body,
                          key: ValueKey('news-text-${post.id}'),
                          style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                        ),
                      if (media.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'У дописі є ${media.join(' і ')} — їх видно в стрічці каналу.',
                            style: muted,
                          ),
                        ),
                      TextButton.icon(
                        key: ValueKey('news-open-${post.id}'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 44),
                        ),
                        onPressed: onOpenChannel,
                        iconAlignment: IconAlignment.end,
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        label: Text('Уся стрічка «${post.channel.title}»'),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
