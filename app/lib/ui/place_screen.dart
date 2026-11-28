import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/place_status.dart';
import '../state/region_controller.dart';
import '../state/settings_controller.dart';
import 'channel_feed.dart';
import 'region_screen.dart';
import 'texts.dart';
import 'theme.dart';

/// Скільки каналів країни показувати на екрані міста до кнопки «ще».
const placeSecondaryLimit = 3;

/// Скільки неофіційних каналів області показувати на екрані міста до кнопки «ще».
const placeOblastLimit = 5;

/// Скільки офіційних каналів показувати до кнопки «ще»: спершу міські, далі обласні.
const placeOfficialLimit = 4;

/// Екран міста чи громади: статус тривоги саме тут, неофіційні канали міста й
/// області (там новини найшвидші), загальнонаціональні, а внизу — офіційні.
/// Усе відкривається всередині застосунку: посилань назовні екран не має.
///
/// Статус бере в контролера екрана області: окремих запитів до сервера екран не робить.
class PlaceScreen extends StatelessWidget {
  const PlaceScreen({
    super.key,
    required this.controller,
    required this.places,
    required this.place,
    required this.settings,
    required this.openLink,
    required this.feedBuilder,
    this.clock,
  });

  final RegionController controller;
  final RegionPlaces places;
  final Place place;
  final SettingsController settings;
  final LinkOpener openLink;
  final FeedBuilder feedBuilder;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(place.name),
        actions: [
          FavoriteButton(settings: settings, places: places, place: place),
          ThemeMenu(settings: settings),
        ],
      ),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: _sections(context),
          );
        },
      ),
    );
  }

  List<Widget> _sections(BuildContext context) {
    const gap = SizedBox(height: 12);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final now = (clock ?? DateTime.now)();

    // Кожен канал показано один раз: найближчий до міста розділ забирає його першим.
    final shown = <String>{};
    List<Channel> once(Iterable<Channel> channels) =>
        [for (final c in channels) if (shown.add(c.id.toLowerCase())) c];
    final official = once([
      ...place.channels.where((c) => c.official),
      ...places.oblastChannels.where((c) => c.official),
    ]);
    final city = once(place.channels.where((c) => !c.official));
    final oblast = once(places.oblastChannels.where((c) => !c.official));
    final national = once(places.national);
    final hromada = place.kind == 'hromada';

    void open(Channel channel) => showChannelFeed(context, channel, feedBuilder: feedBuilder);

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          [
            places.title,
            ?place.raion,
            if (place.occupied) 'тимчасово окуповане',
          ].join(' · '),
          style: muted,
        ),
      ),
      _PlaceStatusCard(controller: controller, place: place, now: now),
      gap,
      // У громади без окремих каналів одразу йдуть канали області.
      if (!hromada || city.isNotEmpty) ...[
        ChannelSection(
          key: const Key('place-city-channels'),
          title: hromada ? 'Що кажуть у громаді' : 'Що кажуть у місті',
          channels: city,
          onOpen: open,
          empty: 'Окремих каналів міста в базі ще немає. Нижче — канали області.',
        ),
        gap,
      ],
      if (oblast.isNotEmpty) ...[
        ChannelSection(
          key: const Key('place-oblast-channels'),
          title: oblastTopTitle(
            oblast.length,
            limit: hromada && city.isEmpty ? 10 : placeOblastLimit,
          ),
          channels: oblast,
          onOpen: open,
          limit: hromada && city.isEmpty ? 10 : placeOblastLimit,
          numbered: true,
        ),
        gap,
      ],
      if (national.isNotEmpty) ...[
        ChannelSection(
          title: 'Вся Україна',
          channels: national,
          onOpen: open,
          limit: placeSecondaryLimit,
        ),
        gap,
      ],
      if (official.isNotEmpty) ...[
        ChannelSection(
          key: const Key('place-official'),
          title: 'Офіційні новини',
          channels: official,
          onOpen: open,
          limit: placeOfficialLimit,
        ),
        gap,
      ],
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(places.note, style: muted),
      ),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(disclaimerText, style: muted),
      ),
    ];
  }
}

/// Зірочка «Мої міста»: місто з'являється на головному екрані зі своїм статусом.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.settings,
    required this.places,
    required this.place,
  });

  final SettingsController settings;
  final RegionPlaces places;
  final Place place;

  Future<void> _toggle(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final wasFavorite = settings.isFavorite(places.uid, place.id);
    final done = await settings.toggleFavorite(
      FavoritePlace(
        oblastUid: places.uid,
        placeId: place.id,
        name: place.name,
        raionUid: place.raionUid,
        hromadaUid: place.hromadaUid,
      ),
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !done
              ? 'У «Моїх містах» уже ${SettingsController.maxFavorites} міст'
              : wasFavorite
              ? 'Прибрано з «Моїх міст»'
              : 'Додано до «Моїх міст» на головному екрані',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final on = settings.isFavorite(places.uid, place.id);
        return IconButton(
          tooltip: on ? 'Прибрати з «Моїх міст»' : 'Додати до «Моїх міст»',
          isSelected: on,
          icon: Icon(on ? Icons.star : Icons.star_border),
          onPressed: () => _toggle(context),
        );
      },
    );
  }
}

/// Статус тривоги для міста з офіційних даних області.
class _PlaceStatusCard extends StatelessWidget {
  const _PlaceStatusCard({required this.controller, required this.place, required this.now});

  final RegionController controller;
  final Place place;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final status = controller.status;
    if (status == null) {
      final error = controller.error;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            error == null ? 'Отримуємо дані…' : errorTexts(error.kind).title,
            style: text.titleMedium,
          ),
        ),
      );
    }

    final result = placeStatus(status, place);
    // Для громади без міста в базі — «громади», не «міста».
    final of = place.kind == 'hromada' ? 'громади' : 'міста';
    final String headline;
    final String? details;
    if (result.alert) {
      headline = alertTypeLabel(result.alerts.first.alertType);
      details = switch (result.scope!) {
        PlaceAlertScope.oblast => 'В усій області',
        PlaceAlertScope.raion => 'У районі $of: ${place.raion}',
        PlaceAlertScope.hromada => 'У громаді $of',
      };
    } else if (result.reliable && !controller.calmTrusted) {
      // Дані застаріли: «тривоги немає» вже не підтверджено.
      headline = 'Статус невідомий';
      details = 'Дані застаріли — оновлюю.';
    } else if (result.reliable) {
      headline = place.hromadaUid != null
          ? (place.kind == 'hromada' ? 'У громаді тривоги немає' : 'У громаді міста тривоги немає')
          : 'Тривог немає';
      details = result.regionHasAlerts ? 'В інших частинах області тривога є' : null;
    } else {
      // Громаду міста не встановлено, а в області тривога: не вгадуємо.
      headline = 'Тривога в частині області';
      details = 'Чи стосується вона $of, застосунок не знає: дивіться карту області.';
    }
    final palette = alertPalette(context, alert: result.alert, level: result.level);
    final startedAt = result.startedAt;
    // «Не знаю» не має виглядати як «спокійно»: інший значок і рамка.
    final unknown = !result.alert && (!result.reliable || !controller.calmTrusted);
    final body = text.bodyMedium?.copyWith(color: palette.foreground);
    final level = levelLabel(result.level);

    return Card(
      key: const Key('place-status'),
      color: palette.background,
      shape: unknown
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Theme.of(context).colorScheme.outline, width: 1.5),
            )
          : null,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (controller.isStale && controller.receivedAt != null) ...[
              Text(
                'Дані можуть бути застарілими. '
                'Останнє оновлення: ${formatClock(controller.receivedAt!)}.',
                style: text.bodySmall?.copyWith(color: palette.foreground),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Icon(
                  result.alert
                      ? Icons.warning_amber_rounded
                      : unknown
                      ? Icons.help_outline
                      : Icons.check_circle_outline,
                  key: Key(
                    result.alert
                        ? 'place-status-alert'
                        : unknown
                        ? 'place-status-unknown'
                        : 'place-status-quiet',
                  ),
                  size: 26,
                  color: palette.foreground,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    headline,
                    style: text.titleMedium?.copyWith(
                      color: palette.foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (details != null) ...[const SizedBox(height: 4), Text(details, style: body)],
            if (result.alert && (level != null || startedAt != null)) ...[
              const SizedBox(height: 2),
              Text(
                [?level, if (startedAt != null) sinceLine(startedAt, now)].join(' · '),
                style: body,
              ),
            ],
            const SizedBox(height: 2),
            Text(
              'За даними джерела станом на ${formatClock(status.source.checkedAt)}',
              style: text.bodySmall?.copyWith(color: palette.foreground),
            ),
          ],
        ),
      ),
    );
  }
}

/// Перелік каналів: назва, підписники й позначка офіційного каналу.
/// Довгий перелік згорнуто до [limit] рядків із кнопкою «ще».
class ChannelSection extends StatefulWidget {
  const ChannelSection({
    super.key,
    required this.title,
    required this.channels,
    required this.onOpen,
    this.limit,
    this.empty,
    this.numbered = false,
  });

  final String title;
  final List<Channel> channels;
  final ValueChanged<Channel> onOpen;
  final int? limit;

  /// Текст для порожнього переліку. Без нього порожній перелік не показується.
  final String? empty;

  /// Пронумерований топ: 1, 2, 3… у порядку корисності каналу.
  final bool numbered;

  @override
  State<ChannelSection> createState() => _ChannelSectionState();
}

class _ChannelSectionState extends State<ChannelSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final channels = widget.channels;
    final empty = widget.empty;
    if (channels.isEmpty && empty == null) {
      return const SizedBox.shrink();
    }
    final limit = widget.limit;
    final shown = !_expanded && limit != null && channels.length > limit
        ? channels.take(limit).toList()
        : channels;
    final hidden = channels.length - shown.length;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 4),
              child: Text(widget.title, style: theme.textTheme.titleMedium),
            ),
            if (channels.isEmpty && empty != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(empty, style: muted),
              ),
            for (final (index, channel) in shown.indexed)
              ChannelRow(
                channel: channel,
                rank: widget.numbered ? index + 1 : null,
                onTap: () => widget.onOpen(channel),
              ),
            if (hidden > 0)
              TextButton(
                onPressed: () => setState(() => _expanded = true),
                child: Text('Показати ще $hidden'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Заголовок топу каналів області: «Топ-10: що кажуть в області».
/// Каналів менше — число чесне («Топ-4»); один-два канали — це ще не топ.
String oblastTopTitle(int count, {int? limit}) {
  final shown = limit == null || count < limit ? count : limit;
  return shown < 3 ? 'Що кажуть в області' : 'Топ-$shown: що кажуть в області';
}

/// Рядок каналу в переліку: номер у топі (якщо є), назва в один рядок і підпис.
/// Компактний, щоб десять каналів уміщалися на екрані без прокрутки.
class ChannelRow extends StatelessWidget {
  const ChannelRow({super.key, required this.channel, required this.onTap, this.rank});

  final Channel channel;
  final VoidCallback onTap;

  /// Місце в топі; null — без номера.
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = channelSubtitle(channel);
    final rank = this.rank;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          // Не менше 48 пікселів — зручно влучити пальцем.
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                if (rank != null) ...[
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$rank',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        channel.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «Офіційний канал», «243 тис. підписників · медіа», «12 тис. підписників · рос.»
String channelSubtitle(Channel channel) {
  final subscribers = channel.subscribers;
  return [
    if (channel.official) 'Офіційний канал',
    if (subscribers != null) subscribersLabel(subscribers),
    if (!channel.official && channel.category == 'media') 'медіа',
    // Ідентифікатор канал указує сам в описі; реєстр Нацради не перевірено, тому без
    // слова «зареєстроване».
    if (channel.mediaId != null) 'ідентифікатор ${channel.mediaId}',
    if (channel.language == 'ru') 'рос. мовою',
    if (subscribers == null && !channel.official && channel.description.isNotEmpty)
      channel.description,
  ].join(' · ');
}
