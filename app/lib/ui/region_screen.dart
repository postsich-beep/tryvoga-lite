import 'dart:async';

import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/client.dart';
import '../api/models.dart';
import '../geo/oblast_geo.dart';
import '../news/news_source.dart';
import '../state/hromada_place.dart';
import '../state/place_status.dart';
import '../state/region_controller.dart';
import '../state/settings_controller.dart';
import 'channel_feed.dart';
import 'location_dot.dart';
import 'map_palette.dart';
import 'news_card.dart';
import 'oblast_map.dart';
import 'oblast_map_page.dart';
import 'place_screen.dart';
import 'texts.dart';
import 'theme.dart';

typedef LinkOpener = Future<void> Function(String url);

/// Відкриває посилання в Telegram або браузері. Лише вебадреси.
Future<void> openExternally(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

Widget defaultFeedBuilder(Channel channel) => ChannelFeedView(channel: channel);

/// Екран регіону: статус тривоги, карта області з тривогами, канали й джерело даних.
class RegionScreen extends StatefulWidget {
  const RegionScreen({
    super.key,
    required this.api,
    required this.settings,
    required this.regionUid,
    this.clock,
    this.openLink = openExternally,
    this.feedBuilder = defaultFeedBuilder,
    this.oblastGeoLoader = OblastGeo.load,
    this.initialPlaceId,
    this.myPoint,
    this.news,
  });

  final RegionApi api;
  final SettingsController settings;
  final String regionUid;

  /// Годинник для тестів.
  final DateTime Function()? clock;

  /// Відкриває посилання на джерело статусу.
  final LinkOpener openLink;

  /// Будує стрічку каналу. Тести підставляють власну: вебперегляд у них недоступний.
  final FeedBuilder feedBuilder;

  /// Завантажує карту області з громадами.
  final OblastGeoLoader oblastGeoLoader;

  /// Місто, екран якого відкрити одразу, щойно завантажиться база міст («Мої міста»).
  final String? initialPlaceId;

  /// Де телефон, якщо екран відкрито кнопкою «Де я». Лише для позначки на карті.
  final LatLng? myPoint;

  /// Звідки брати топ новин області. Без нього — сторінки Telegram, які
  /// завантажує сам телефон.
  final NewsSource? news;

  @override
  State<RegionScreen> createState() => _RegionScreenState();
}

class _RegionScreenState extends State<RegionScreen> with WidgetsBindingObserver {
  late final RegionController _controller;
  late final Future<OblastGeo> _oblastGeo;

  /// Карта області, коли завантажилася. Без неї міста показує перелік.
  OblastGeo? _geo;
  bool _geoFailed = false;

  @override
  void initState() {
    super.initState();
    // Помилку завантаження обробляє сам екран: без карти лишається перелік локацій.
    _oblastGeo = widget.oblastGeoLoader(widget.regionUid)..ignore();
    // Карта може бути готова ще до кінця initState (у тестах): перебудова екрана —
    // окремою мікрозадачею, коли стан уже в дереві.
    void loaded(VoidCallback change) {
      change();
      scheduleMicrotask(() {
        if (mounted) {
          setState(() {});
          _openInitialPlace();
        }
      });
    }

    _oblastGeo.then(
      (geo) => loaded(() => _geo = geo),
      onError: (Object _) => loaded(() => _geoFailed = true),
    );
    _controller = RegionController(
      api: widget.api,
      regionUid: widget.regionUid,
      clock: widget.clock,
    );
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_openInitialPlace);
    _controller.start();
  }

  bool _initialPlaceOpened = false;

  final _newsKey = GlobalKey<NewsCardState>();

  /// Відкриває місто чи громаду з «Моїх міст», щойно готові база міст і карта.
  /// Лише один раз.
  void _openInitialPlace() {
    final id = widget.initialPlaceId;
    final places = _controller.places;
    if (_initialPlaceOpened || id == null || places == null) {
      return;
    }
    // Громаді без міста в базі потрібна карта області: чекаємо на неї.
    if (id.startsWith(hromadaPlacePrefix) && _geo == null && !_geoFailed) {
      return;
    }
    _initialPlaceOpened = true;
    final place = placeById(id, _geo, places);
    if (place != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openPlace(places, place);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _controller.start();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // Згорнутий застосунок сервер не опитує.
        _controller.stop();
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_openInitialPlace);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(appName),
        actions: [ThemeMenu(settings: widget.settings)],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([_controller, widget.settings]),
        builder: (context, _) {
          return RefreshIndicator(
            onRefresh: () async {
              await Future.wait([
                _controller.refresh(),
                _newsKey.currentState?.refresh() ?? Future<void>.value(),
              ]);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: _sections(),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _sections() {
    const gap = SizedBox(height: 12);
    final now = (widget.clock ?? DateTime.now)();
    final status = _controller.status;
    final error = _controller.error;
    final receivedAt = _controller.receivedAt;

    final List<Widget> main;
    if (status != null) {
      main = [
        if (_controller.isStale && receivedAt != null) ...[
          _StaleBanner(receivedAt: receivedAt),
          gap,
        ],
        _StatusCard(status: status, now: now),
        _Where(
          geo: _oblastGeo,
          alerts: status.alerts,
          now: now,
          myPoint: widget.myPoint,
          onHromadaTap: _openHromada,
          onExpand: _openMap,
        ),
        if (status.threats.isNotEmpty || status.notes.isNotEmpty) ...[
          gap,
          _ThreatsCard(status: status),
        ],
      ];
    } else if (error != null) {
      main = [_UnknownCard(kind: error.kind)];
    } else {
      main = const [_Loading()];
    }

    final places = _controller.places;
    // Неофіційні канали області — головне: там новини найшвидші. Офіційні — окремою
    // стрічкою внизу.
    final unofficial = [...?places?.oblastChannels.where((c) => !c.official)];
    final official = [...?places?.oblastChannels.where((c) => c.official)];
    // Канал із топу області (Ванёк на Миколаївщині) у «Вся Україна» не повторюється.
    final inTop = {for (final c in unofficial) c.id.toLowerCase()};
    final national = [...?places?.national.where((c) => !inTop.contains(c.id.toLowerCase()))];
    return [
      ...main,
      gap,
      // Перелік міст — лише коли карти громад для регіону немає (Київ, Крим).
      if (places != null && places.places.isNotEmpty && _geoFailed) ...[
        PlacesCard(
          places: places,
          status: status,
          onOpen: (place) => _openPlace(places, place),
        ),
        gap,
      ],
      if (places != null && unofficial.isNotEmpty) ...[
        // Головне про область — свіжі новини її каналів, лише заголовки.
        NewsCard(
          key: _newsKey,
          channels: unofficial.take(regionChannelLimit).toList(),
          source: widget.news ?? TelegramNews.shared,
          onOpenChannel: _openChannel,
          now: widget.clock ?? DateTime.now,
        ),
        gap,
      ],
      if (places != null) ...[
        ChannelSection(
          key: const Key('region-unofficial'),
          title: oblastTopTitle(unofficial.length, limit: regionChannelLimit),
          channels: unofficial,
          onOpen: _openChannel,
          limit: regionChannelLimit,
          numbered: true,
          empty: 'Неофіційних каналів області в базі ще немає.',
        ),
        gap,
        if (national.isNotEmpty) ...[
          ChannelSection(
            title: 'Вся Україна',
            channels: national,
            onOpen: _openChannel,
            limit: placeSecondaryLimit,
          ),
          gap,
        ],
        if (official.isNotEmpty) ...[
          ChannelSection(
            key: const Key('region-official'),
            title: 'Офіційні новини',
            channels: official,
            onOpen: _openChannel,
            limit: placeSecondaryLimit,
          ),
          gap,
        ],
      ] else if (_controller.channels.isNotEmpty) ...[
        _ChannelsCard(channels: _controller.channels, onOpen: _openChannel),
        gap,
      ],
      _Footer(status: status, openLink: widget.openLink),
    ];
  }

  /// Громада, на яку натиснули на карті: її екран зі статусом і каналами.
  void _openHromada(Hromada hromada) {
    final places = _controller.places;
    final geo = _geo;
    final place = geo == null || places == null ? null : placeForHromada(geo, hromada, places);
    if (places == null || place == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${hromada.title}: канали ще завантажуються')));
      return;
    }
    _openPlace(places, place);
  }

  /// Карта області на весь екран: збільшення пальцями й вибір громади.
  void _openMap() {
    final geo = _geo;
    final status = _controller.status;
    if (geo == null) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => OblastMapPage(
          geo: geo,
          title: status?.title ?? '',
          controller: _controller,
          myPoint: widget.myPoint,
          onOpen: _openHromada,
        ),
      ),
    );
  }

  void _openChannel(Channel channel) {
    showChannelFeed(context, channel, feedBuilder: widget.feedBuilder);
  }

  void _openPlace(RegionPlaces places, Place place) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PlaceScreen(
          controller: _controller,
          places: places,
          place: place,
          settings: widget.settings,
          openLink: widget.openLink,
          feedBuilder: widget.feedBuilder,
          clock: widget.clock,
        ),
      ),
    );
  }
}

/// Скільки неофіційних каналів області показувати до кнопки «Показати ще»: топ-10.
const regionChannelLimit = 10;

/// Скільки міст показувати в картці області до кнопки «Усі міста».
const placesCardLimit = 6;

/// Міста області: обласний центр і кілька міст, решта — у переліку з пошуком.
/// Крапка біля міста — тривога в його громаді, районі чи всій області.
class PlacesCard extends StatelessWidget {
  const PlacesCard({super.key, required this.places, required this.status, required this.onOpen});

  final RegionPlaces places;
  final RegionStatus? status;
  final ValueChanged<Place> onOpen;

  void _showAll(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.85,
        child: PlacePicker(
          places: places.places,
          status: status,
          onOpen: (place) {
            Navigator.of(sheetContext).pop();
            onOpen(place);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = places.places;
    final shown = all.take(placesCardLimit).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('Міста'),
            for (final place in shown) PlaceTile(place: place, status: status, onOpen: onOpen),
            if (all.length > shown.length)
              TextButton(
                onPressed: () => _showAll(context),
                child: Text('Усі міста · ${all.length}'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Рядок міста в переліку.
class PlaceTile extends StatelessWidget {
  const PlaceTile({super.key, required this.place, required this.status, required this.onOpen});

  final Place place;
  final RegionStatus? status;
  final ValueChanged<Place> onOpen;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    final result = status == null ? null : placeStatus(status, place);
    final palette = MapPalette.of(context);
    final count = place.channels.length;
    final subtitle = [
      if (place.isOblastCenter) 'обласний центр',
      if (place.occupied) 'тимчасово окуповане',
      count == 0 ? 'канали області' : channelCountLabel(count),
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: SizedBox(
        width: 12,
        child: Center(
          child: result != null && result.alert
              ? Semantics(
                  key: Key('place-alert-${place.id}'),
                  label: 'тривога',
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: result.level == 'yellow' ? palette.yellow : palette.red,
                      shape: BoxShape.circle,
                    ),
                  ),
                )
              : result != null && !result.reliable
              // Тривога в частині області, а чи в місті — невідомо: порожнє коло, не «спокійно».
              ? Semantics(
                  key: Key('place-unknown-${place.id}'),
                  label: 'статус невідомий',
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        width: 1.5,
                      ),
                    ),
                  ),
                )
              : null,
        ),
      ),
      minLeadingWidth: 12,
      title: Text(place.name),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => onOpen(place),
    );
  }
}

/// Усі міста області з пошуком за назвою чи районом.
class PlacePicker extends StatefulWidget {
  const PlacePicker({super.key, required this.places, required this.status, required this.onOpen});

  final List<Place> places;
  final RegionStatus? status;
  final ValueChanged<Place> onOpen;

  @override
  State<PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<PlacePicker> {
  String _query = '';

  static String _norm(String value) =>
      value.toLowerCase().replaceAll(RegExp('[’ʼ\']'), '').trim();

  @override
  Widget build(BuildContext context) {
    final query = _norm(_query);
    final found = [
      for (final place in widget.places)
        if (query.isEmpty ||
            _norm(place.name).contains(query) ||
            _norm(place.raion ?? '').contains(query))
          place,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          TextField(
            autofocus: false,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Місто або район',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: found.isEmpty
                ? const Center(child: Text('Нічого не знайдено'))
                : ListView(
                    children: [
                      for (final place in found)
                        PlaceTile(place: place, status: widget.status, onOpen: widget.onOpen),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Перемикач теми: системна, світла, темна.
class ThemeMenu extends StatelessWidget {
  const ThemeMenu({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        return PopupMenuButton<ThemeMode>(
          tooltip: 'Тема оформлення',
          icon: Icon(switch (settings.themeMode) {
            ThemeMode.light => Icons.light_mode_outlined,
            ThemeMode.dark => Icons.dark_mode_outlined,
            ThemeMode.system => Icons.brightness_auto_outlined,
          }),
          initialValue: settings.themeMode,
          onSelected: settings.setThemeMode,
          itemBuilder: (context) => const [
            PopupMenuItem(value: ThemeMode.system, child: Text('Як у системі')),
            PopupMenuItem(value: ThemeMode.light, child: Text('Світла тема')),
            PopupMenuItem(value: ThemeMode.dark, child: Text('Темна тема')),
          ],
        );
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Отримуємо дані…'),
        ],
      ),
    );
  }
}

/// Статусу немає: помилка зв'язку або сервер без даних.
class _UnknownCard extends StatelessWidget {
  const _UnknownCard({required this.kind});

  final ApiErrorKind kind;

  @override
  Widget build(BuildContext context) {
    final texts = errorTexts(kind);
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.help_outline, size: 32, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(child: Text(texts.title, style: theme.textTheme.titleLarge)),
              ],
            ),
            const SizedBox(height: 12),
            Text(texts.text),
          ],
        ),
      ),
    );
  }
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.receivedAt});

  final DateTime receivedAt;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.schedule, color: scheme.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Дані можуть бути застарілими. '
                'Останнє оновлення: ${formatClock(receivedAt)}.',
                style: TextStyle(color: scheme.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Головна картка: чи є тривога, де, якого рівня й відколи.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status, required this.now});

  final RegionStatus status;
  final DateTime now;

  String get _headline {
    if (status.coverage == Coverage.none) {
      return coverageLabel(Coverage.none);
    }
    if (status.alertTypes.isEmpty || status.alertTypes.contains('air_raid')) {
      return alertTypeLabel('air_raid');
    }
    return alertTypeLabel(status.alertTypes.first);
  }

  /// Короткий рівень після назви тривоги: «жовта», «червона».
  String? get _level => switch (status.alertLevel) {
    'yellow' => 'жовта',
    'red' => 'червона',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final palette = statusPalette(context, status);
    final text = Theme.of(context).textTheme;
    final quiet = status.coverage == Coverage.none;
    final level = _level;
    final startedAt = status.startedAt;
    final small = text.bodyMedium?.copyWith(color: palette.foreground);

    // Невелика плашка: головне — карта й канали під нею.
    final headline = quiet || level == null ? _headline : '$_headline · $level';
    final details = [
      status.title,
      if (!quiet) coverageLabel(status.coverage).toLowerCase(),
      if (quiet)
        'станом на ${formatClock(status.source.checkedAt)}'
      else if (startedAt != null)
        sinceLine(startedAt, now),
    ].join(' · ');

    return Card(
      key: const Key('region-status'),
      color: palette.background,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Row(
          children: [
            Icon(
              quiet ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              size: 26,
              color: palette.foreground,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headline,
                    style: text.titleMedium?.copyWith(
                      color: palette.foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(details, style: small),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

/// Де саме діє тривога: карта області, а якщо карти немає — перелік локацій.
class _Where extends StatelessWidget {
  const _Where({
    required this.geo,
    required this.alerts,
    required this.now,
    required this.onHromadaTap,
    required this.onExpand,
    this.myPoint,
  });

  final Future<OblastGeo> geo;
  final List<AlertItem> alerts;
  final DateTime now;
  final LatLng? myPoint;
  final ValueChanged<Hromada> onHromadaTap;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<OblastGeo>(
      future: geo,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final Widget child;
        if (data != null) {
          child = _OblastMapCard(
            geo: data,
            alerts: alerts,
            now: now,
            myPoint: myPoint,
            onHromadaTap: onHromadaTap,
            onExpand: onExpand,
          );
        } else if (snapshot.hasError && alerts.isNotEmpty) {
          // Карти громад для цього регіону немає (місто, Крим).
          child = _LocationsCard(alerts: alerts, now: now);
        } else {
          return const SizedBox.shrink();
        }
        return Padding(padding: const EdgeInsets.only(top: 12), child: child);
      },
    );
  }
}

/// Карта області: громади зафарбовано за рівнем тривоги. Натискання на громаду
/// відкриває її екран, кнопка в куті — карту на весь екран зі збільшенням.
class _OblastMapCard extends StatelessWidget {
  const _OblastMapCard({
    required this.geo,
    required this.alerts,
    required this.now,
    required this.onHromadaTap,
    required this.onExpand,
    this.myPoint,
  });

  final OblastGeo geo;
  final List<AlertItem> alerts;
  final DateTime now;
  final LatLng? myPoint;
  final ValueChanged<Hromada> onHromadaTap;
  final VoidCallback onExpand;

  /// Висота карти: більша, ніж раніше, — громаду легко влучити пальцем.
  static const mapHeight = 260.0;

  static String _title(AlertItem alert) => alert.locationTitle ?? 'локацію не вказано';

  void _showList(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            const _CardTitle('Де саме'),
            for (final alert in alerts) _LocationRow(alert: alert, now: now),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final onMap = OblastAlerts(geo, alerts);
    final hasAlerts = alerts.isNotEmpty;
    final myPoint = this.myPoint;
    // Місце приблизне: біля межі громад телефон може показати сусідню.
    final myHromada = myPoint == null ? null : geo.hromadaAt(myPoint);

    return Card(
      key: const Key('oblast-map-card'),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final full = constraints.maxWidth;
                  final size = OblastMap.sizeFor(geo, full, maxHeight: mapHeight);
                  // Назви вміщаються поруч із картою, якщо область вузька.
                  final beside = hasAlerts && full - size.width >= _LocationNames.minWidth;
                  final map = Semantics(
                    image: true,
                    label: hasAlerts
                        ? 'Карта області. Тривога: ${alerts.map(_title).join(', ')}'
                        : 'Карта області',
                    child: SizedBox(
                      width: beside ? size.width : full,
                      height: size.height,
                      child: OblastMap(
                        geo: geo,
                        alerts: onMap,
                        myPoint: myPoint,
                        maxHeight: mapHeight,
                        onHromadaTap: onHromadaTap,
                      ),
                    ),
                  );
                  return Stack(
                    children: [
                      if (beside)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            map,
                            Expanded(
                              child: SizedBox(
                                height: size.height,
                                child: _LocationNames(alerts: alerts),
                              ),
                            ),
                          ],
                        )
                      else
                        map,
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Column(
                          children: [
                            IconButton(
                              key: const Key('oblast-map-expand'),
                              tooltip: 'Збільшити карту',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.open_in_full, size: 20),
                              onPressed: onExpand,
                            ),
                            if (hasAlerts)
                              IconButton(
                                tooltip: 'Перелік локацій',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.format_list_bulleted, size: 20),
                                onPressed: () => _showList(context),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              if (myHromada != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                  child: Row(
                    children: [
                      const ExcludeSemantics(child: MyLocationDot()),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Ви приблизно тут: ${myHromada.title}', style: muted),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                child: Text(
                  'Натисніть на громаду — її статус і канали. Кожне село входить у свою громаду.',
                  style: muted,
                ),
              ),
              // Локації, для яких на карті немає фігури, названо словами.
              if (onMap.offMap.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: Text(
                    'Не позначено на карті: ${onMap.offMap.map(_title).join(', ')}',
                    style: muted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Назви локацій із тривогою поруч із картою області: кілька перших, решта — у переліку.
class _LocationNames extends StatelessWidget {
  const _LocationNames({required this.alerts});

  final List<AlertItem> alerts;

  /// Найменша ширина, за якої назви ще читаються.
  static const minWidth = 112.0;
  static const _lineHeight = 20.0;

  /// Місце під кнопкою переліку у верхньому куті картки.
  static const _top = 36.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = MapPalette.of(context);
    final style = theme.textTheme.bodySmall;
    final muted = style?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    // Одна локація — один рядок, з найвищим рівнем серед її тривог.
    final levels = <String, bool>{};
    for (final alert in alerts) {
      final title = shortLocation(alert.locationTitle ?? 'Локацію не вказано');
      final yellow = alert.alertLevel == 'yellow';
      levels[title] = (levels[title] ?? true) && yellow;
    }
    final titles = levels.keys.toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final lines = ((constraints.maxHeight - _top) / _lineHeight).floor();
        final shown = titles.length <= lines ? titles.length : lines - 1;
        return Padding(
          padding: const EdgeInsets.only(left: 8, top: _top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final title in titles.take(shown))
                SizedBox(
                  height: _lineHeight,
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: levels[title]! ? palette.yellow : palette.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                    ],
                  ),
                ),
              if (shown < titles.length)
                SizedBox(
                  height: _lineHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('ще ${titles.length - shown}', style: muted),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Перелік локацій із чинною тривогою: для регіонів без карти громад.
class _LocationsCard extends StatelessWidget {
  const _LocationsCard({required this.alerts, required this.now});

  final List<AlertItem> alerts;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('Де саме'),
            for (final alert in alerts) _LocationRow(alert: alert, now: now),
          ],
        ),
      ),
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({required this.alert, required this.now});

  final AlertItem alert;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = alertPalette(context, alert: true, level: alert.alertLevel);
    final startedAt = alert.startedAt;
    final details = [
      alertTypeLabel(alert.alertType),
      ?levelLabel(alert.alertLevel)?.toLowerCase(),
      if (startedAt != null) 'з ${formatMoment(startedAt, now)}',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 12),
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: palette.background,
                shape: BoxShape.circle,
                border: Border.all(color: palette.foreground),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  alert.locationTitle ?? 'Локацію не вказано',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  details,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Тип загрози й примітки, якщо джерело їх повідомляє. Формулювання джерела без змін.
class _ThreatsCard extends StatelessWidget {
  const _ThreatsCard({required this.status});

  final RegionStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('Загрози за даними джерела'),
            for (final threat in status.threats)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [threat.label, ?levelLabel(threat.level)?.toLowerCase()].join(' · '),
                      style: theme.textTheme.titleSmall,
                    ),
                    for (final message in threat.sourceMessages) Text(message, style: muted),
                  ],
                ),
              ),
            for (final note in status.notes)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(note),
              ),
          ],
        ),
      ),
    );
  }
}

/// Telegram-канали регіону: спершу місцеві, далі загальнонаціональні.
/// Канал відкривається у вікні всередині застосунку, а не в Telegram.
class _ChannelsCard extends StatelessWidget {
  const _ChannelsCard({required this.channels, required this.onOpen});

  final List<Channel> channels;

  /// Відкриває стрічку каналу у вікні всередині застосунку.
  final ValueChanged<Channel> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('Що пишуть канали'),
            for (final channel in channels)
              ChannelRow(channel: channel, onTap: () => onOpen(channel)),
            const SizedBox(height: 4),
            Text(channelsNote, style: muted?.copyWith(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

/// Джерело статусу й застереження.
class _Footer extends StatelessWidget {
  const _Footer({required this.status, required this.openLink});

  final RegionStatus? status;
  final LinkOpener openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final status = this.status;
    final sourceDisclaimer = status?.disclaimer;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (status != null) ...[
            InkWell(
              onTap: status.source.url.isEmpty ? null : () => openLink(status.source.url),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Джерело статусу: ${status.source.name}',
                  style: muted?.copyWith(decoration: TextDecoration.underline),
                ),
              ),
            ),
            Text(
              'Джерело підтвердило дані о ${formatClock(status.source.checkedAt)}',
              style: muted,
            ),
            if (sourceDisclaimer != null) ...[
              const SizedBox(height: 8),
              Text(sourceDisclaimer, style: muted),
            ],
            const SizedBox(height: 12),
          ],
          Text(disclaimerText, style: muted),
        ],
      ),
    );
  }
}
