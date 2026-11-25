import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/place_status.dart';
import '../state/region_controller.dart';
import '../state/settings_controller.dart';
import 'channel_feed.dart';
import 'region_screen.dart';
import 'texts.dart';
import 'theme.dart';

/// Скільки каналів області й країни показувати на екрані міста до кнопки «ще».
const placeSecondaryLimit = 3;

/// Скільки офіційних каналів показувати до кнопки «ще»: спершу міські, далі обласні.
const placeOfficialLimit = 4;

/// Екран міста: статус тривоги для міста, його канали, офіційні джерела,
/// далі канали області й загальнонаціональні.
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
    final links = [...place.links, ...places.oblastLinks];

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
      if (official.isNotEmpty) ...[
        ChannelSection(
          title: 'Офіційно',
          channels: official,
          onOpen: open,
          limit: placeOfficialLimit,
        ),
        gap,
      ],
      ChannelSection(
        key: const Key('place-city-channels'),
        title: 'Що кажуть у місті',
        channels: city,
        onOpen: open,
        empty: 'Окремих каналів міста в базі ще немає. Нижче — канали області.',
      ),
      gap,
      if (oblast.isNotEmpty) ...[
        ChannelSection(
          title: 'Що кажуть в області',
          channels: oblast,
          onOpen: open,
          limit: placeSecondaryLimit,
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
      if (links.isNotEmpty) ...[
        _LinksCard(links: links, openLink: openLink),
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
    final String headline;
    final String? details;
    if (result.alert) {
      headline = alertTypeLabel(result.alerts.first.alertType);
      details = switch (result.scope!) {
        PlaceAlertScope.oblast => 'В усій області',
        PlaceAlertScope.raion => 'У районі міста: ${place.raion}',
        PlaceAlertScope.hromada => 'У громаді міста',
      };
    } else if (result.reliable) {
      headline = place.hromadaUid != null ? 'У громаді міста тривоги немає' : 'Тривог немає';
      details = result.regionHasAlerts ? 'В інших частинах області тривога є' : null;
    } else {
      // Громаду міста не встановлено, а в області тривога: не вгадуємо.
      headline = 'Тривога в частині області';
      details = 'Чи стосується вона міста, застосунок не знає: дивіться карту області.';
    }
    final palette = alertPalette(context, alert: result.alert, level: result.level);
    final startedAt = result.startedAt;
    // «Не знаю» не має виглядати як «спокійно»: інший значок і рамка.
    final unknown = !result.alert && !result.reliable;
    final body = text.bodyLarge?.copyWith(color: palette.foreground);

    return Card(
      key: const Key('place-status'),
      color: palette.background,
      shape: unknown
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Theme.of(context).colorScheme.outline, width: 1.5),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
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
                  size: 32,
                  color: palette.foreground,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    headline,
                    style: text.titleLarge?.copyWith(
                      color: palette.foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (details != null) ...[const SizedBox(height: 8), Text(details, style: body)],
            if (result.alert && levelLabel(result.level) != null) ...[
              const SizedBox(height: 4),
              Text(
                [levelLabel(result.level)!, ?levelMeaning(result.level)].join(': '),
                style: body,
              ),
            ],
            if (result.alert && startedAt != null) ...[
              const SizedBox(height: 4),
              Text(sinceLine(startedAt, now), style: body),
            ],
            const SizedBox(height: 4),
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
  });

  final String title;
  final List<Channel> channels;
  final ValueChanged<Channel> onOpen;
  final int? limit;

  /// Текст для порожнього переліку. Без нього порожній перелік не показується.
  final String? empty;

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
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            if (channels.isEmpty && empty != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(empty, style: muted),
              ),
            for (final channel in shown)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(channel.title),
                subtitle: Text(channelSubtitle(channel)),
                trailing: const Icon(Icons.chevron_right),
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

/// Сайти органів влади й медіа. Відкриваються в браузері.
class _LinksCard extends StatelessWidget {
  const _LinksCard({required this.links, required this.openLink});

  final List<PlaceLink> links;
  final LinkOpener openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Сайти: влада й медіа', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            for (final link in links)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(link.title),
                subtitle: Text('${linkKindLabel(link.kind)} · ${Uri.tryParse(link.url)?.host ?? ''}'),
                trailing: const Icon(Icons.open_in_new, size: 20),
                onTap: () => openLink(link.url),
              ),
          ],
        ),
      ),
    );
  }
}
