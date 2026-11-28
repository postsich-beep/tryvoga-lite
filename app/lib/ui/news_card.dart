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

/// Які новини показувати.
enum NewsMode {
  /// Найобговорюваніше за сьогоднішню календарну добу.
  today,

  /// Просто найсвіжіші дописи.
  fresh,

  /// Найобговорюваніше за 7 днів.
  week,

  /// Найобговорюваніше за 30 днів.
  month,

  /// Найобговорюваніше за вибраний день.
  day,
}

class NewsCardState extends State<NewsCard> {
  NewsDigest? _digest;
  bool _loading = false;
  final _expanded = <String>{};
  NewsMode _mode = NewsMode.today;

  /// Вибраний день для [NewsMode.day], опівніч за часом телефона.
  DateTime? _day;

  /// Номер запиту: відповідь на старий запит (після зміни режиму) не показується.
  int _request = 0;

  NewsMode get mode => _mode;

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

  /// Перемкнути режим: свіже, сьогодні, тиждень, місяць або день.
  Future<void> select(NewsMode mode, {DateTime? day}) async {
    setState(() {
      _mode = mode;
      _day = day;
      _digest = null;
      _expanded.clear();
    });
    await _fetch();
  }

  static DateTime _midnight(DateTime moment) {
    final local = moment.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  Future<NewsDigest> _load(bool force) {
    final source = widget.source;
    final channels = widget.channels;
    final now = widget.now();
    final today = _midnight(now);
    switch (_mode) {
      case NewsMode.fresh:
        return source.latest(channels, force: force);
      case NewsMode.today:
        return source.period(
          channels,
          from: today,
          to: now.add(const Duration(minutes: 1)),
          force: force,
        );
      case NewsMode.week:
        return source.period(
          channels,
          from: now.subtract(const Duration(days: 7)),
          to: now.add(const Duration(minutes: 1)),
          maxPages: 12,
          force: force,
        );
      case NewsMode.month:
        return source.period(
          channels,
          from: now.subtract(const Duration(days: 30)),
          to: now.add(const Duration(minutes: 1)),
          maxPages: 25,
          force: force,
        );
      case NewsMode.day:
        final day = _day ?? today;
        final daysAgo = DateTime.utc(today.year, today.month, today.day)
            .difference(DateTime.utc(day.year, day.month, day.day))
            .inDays;
        return source.period(
          channels,
          from: day,
          to: DateTime(day.year, day.month, day.day + 1),
          maxPages: (5 + daysAgo * 3).clamp(5, 30),
          force: force,
        );
    }
  }

  Future<void> _fetch({bool force = false}) async {
    if (widget.channels.isEmpty) {
      return;
    }
    // Без setState: перший виклик — ще з initState.
    _loading = true;
    final request = ++_request;
    NewsDigest? digest;
    try {
      digest = await _load(force);
    } on Exception {
      digest = null;
    }
    if (!mounted || request != _request) {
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

  String _periodLabel(DateTime now) {
    return switch (_mode) {
      NewsMode.today || NewsMode.fresh => 'сьогодні',
      NewsMode.week => 'за тиждень',
      NewsMode.month => 'за місяць',
      NewsMode.day => 'за ${dayLabel(_day ?? now, now).toLowerCase()}',
    };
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
            Expanded(
              child: Text(
                _mode == NewsMode.fresh || _mode == NewsMode.today
                    ? 'Збираю новини з каналів області…'
                    : 'Гортаю давні дописи каналів області…',
                style: muted,
              ),
            ),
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
        child: Text(
          _mode == NewsMode.fresh
              ? 'Свіжих дописів із текстом у каналах області немає.'
              : 'За цей час немає дописів, які помітно зачепили читачів. '
                    'Найновіші — у «Свіже».',
          style: muted,
        ),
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
                  NewsModeBar(
                    mode: _mode,
                    day: _day,
                    now: now,
                    enabled: true,
                    onSelect: (mode, day) => select(mode, day: day),
                  ),
                  if (digest != null && digest.posts.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        _mode == NewsMode.fresh
                            ? newsSummaryLabel(
                                digest.posts.length,
                                digest.channels,
                                formatMoment(digest.loadedAt, now),
                              )
                            : newsTopLabel(
                                digest.posts.length,
                                digest.channels,
                                _periodLabel(now),
                                formatMoment(digest.loadedAt, now),
                              ),
                        style: muted,
                      ),
                    ),
                  if (digest != null && !digest.complete)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        'Telegram віддав не всі давні дописи — оцінено ті, що вдалося завантажити.',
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

/// Перегляди й реакції допису для рядка над заголовком: «· 👁 126 тис · ♡ 412».
List<InlineSpan> _metrics(TelegramPost post, TextStyle? style) {
  final views = post.views;
  final icon = (style?.fontSize ?? 12) + 1;
  InlineSpan glyph(IconData data) => WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Icon(data, size: icon, color: style?.color),
    ),
  );
  return [
    if (views != null) ...[
      const TextSpan(text: ' · '),
      glyph(Icons.visibility_outlined),
      TextSpan(text: compactCount(views)),
    ],
    if (post.reactions > 0) ...[
      const TextSpan(text: ' · '),
      glyph(Icons.favorite_border),
      TextSpan(text: compactCount(post.reactions)),
    ],
  ];
}

/// Перемикач над новинами: найобговорюваніше сьогодні, свіже, тиждень, місяць, день.
class NewsModeBar extends StatelessWidget {
  const NewsModeBar({
    super.key,
    required this.mode,
    required this.day,
    required this.now,
    required this.enabled,
    required this.onSelect,
  });

  final NewsMode mode;
  final DateTime? day;
  final DateTime now;
  final bool enabled;
  final void Function(NewsMode mode, DateTime? day) onSelect;

  Future<void> _pickDay(BuildContext context) async {
    final today = DateTime(now.toLocal().year, now.toLocal().month, now.toLocal().day);
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Найобговорюваніше за день',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (var i = 0; i <= 30; i++)
              ListTile(
                key: ValueKey('news-day-$i'),
                dense: true,
                title: Text(dayLabel(DateTime(today.year, today.month, today.day - i), now)),
                selected: day != null && dayLabel(day!, now) == dayLabel(
                  DateTime(today.year, today.month, today.day - i),
                  now,
                ),
                onTap: () =>
                    Navigator.of(context).pop(DateTime(today.year, today.month, today.day - i)),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      onSelect(NewsMode.day, picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget chip(NewsMode value, String label, {Key? key}) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        key: key ?? ValueKey('news-mode-${value.name}'),
        label: Text(label),
        selected: mode == value,
        visualDensity: VisualDensity.compact,
        onSelected: enabled ? (_) => onSelect(value, null) : null,
      ),
    );
    final picked = day;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip(NewsMode.today, 'Головне сьогодні'),
            chip(NewsMode.fresh, 'Свіже'),
            chip(NewsMode.week, 'Тиждень'),
            chip(NewsMode.month, 'Місяць'),
            ChoiceChip(
              key: const ValueKey('news-mode-day'),
              avatar: const Icon(Icons.calendar_month_outlined, size: 18),
              label: Text(
                mode == NewsMode.day && picked != null ? dayLabel(picked, now) : 'День',
              ),
              selected: mode == NewsMode.day,
              visualDensity: VisualDensity.compact,
              onSelected: enabled ? (_) => _pickDay(context) : null,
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
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: '${formatMoment(post.date, now)} · ${post.channel.title}'),
                            ..._metrics(post, muted),
                          ],
                        ),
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
