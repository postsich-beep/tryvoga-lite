import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../api/client.dart';
import '../api/models.dart';
import '../geo/geo_data.dart';
import '../geo/oblast_geo.dart';
import '../location/locator.dart';
import '../state/live_data.dart';
import '../state/settings_controller.dart';
import '../update/update_service.dart';
import 'channel_feed.dart';
import 'location_dot.dart';
import 'logo.dart';
import 'map_labels.dart';
import 'map_palette.dart';
import 'region_screen.dart';
import 'texts.dart';
import 'update_banner.dart';
import 'update_dialog.dart';

/// Перший екран: карта України з тривогами по областях і районах.
class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.api,
    required this.settings,
    this.geo,
    this.clock,
    this.openLink = openExternally,
    this.feedBuilder = defaultFeedBuilder,
    this.oblastGeoLoader = OblastGeo.load,
    this.updates,
    this.locator,
  });

  final RegionApi api;
  final SettingsController settings;

  /// Геолокація для кнопки «Де я». null — кнопки немає.
  final Locator? locator;

  /// Самооновлення тестових збірок. null там, де його немає.
  final UpdateService? updates;

  /// Межі регіонів. Якщо не задано, завантажуються з ресурсів застосунку.
  final GeoData? geo;

  /// Завантажує карту області для екрана регіону.
  final OblastGeoLoader oblastGeoLoader;

  /// Годинник для тестів.
  final DateTime Function()? clock;
  final LinkOpener openLink;
  final FeedBuilder feedBuilder;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  late final LiveData<MapStatus> _live;
  final _mapController = MapController();
  GeoData? _geo;
  bool _regionOpen = false;

  /// Де телефон, за останнім натисканням «Де я». Зберігається лише на цьому екрані.
  LatLng? _myPoint;
  bool _locating = false;

  /// Карти областей, де тривога є в окремих громадах: щоб намалювати саме ці громади.
  final Map<String, OblastGeo> _oblastGeos = {};
  final Set<String> _oblastGeosAsked = {};

  @override
  void initState() {
    super.initState();
    _live = LiveData<MapStatus>(
      fetch: widget.api.fetchMap,
      markedStale: (status) => status.source.stale,
      clock: widget.clock,
    );
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_onSettings);
    _live.addListener(_loadHromadaShapes);
    // Кожне оновлення статусу — привід перевірити нову версію (не частіше ніж раз на 30 хв):
    // так її знайде й планшет, на якому застосунок відкритий цілодобово.
    _live.addListener(_tickUpdates);
    _live.start();
    widget.updates?.addListener(_offerUpdate);
    widget.updates?.start();
    _geo = widget.geo;
    _hasFavorites = widget.settings.favorites.isNotEmpty;
    if (_geo == null) {
      GeoData.load().then((geo) {
        if (mounted) {
          setState(() => _geo = geo);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (!_regionOpen) {
          _live.start();
        }
        widget.updates?.onResumed();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // Згорнутий застосунок сервер не опитує.
        _live.stop();
      case AppLifecycleState.inactive:
        break;
    }
  }

  bool _hasFavorites = false;

  /// Рядок «Моїх міст» займає місце над картою: карта вписується заново.
  void _onSettings() {
    final has = widget.settings.favorites.isNotEmpty;
    if (has != _hasFavorites && mounted) {
      setState(() => _hasFavorites = has);
    }
  }

  /// Тривогу в окремій громаді чи місті карта країни показує фігурою цієї громади.
  /// Фігури лежать у файлах областей; завантажуються лише ті області, де вони потрібні.
  void _loadHromadaShapes() {
    final status = _live.value;
    if (status == null) {
      return;
    }
    for (final area in status.areas) {
      final local = area.type == 'hromada' || area.type == 'city';
      // Місто-область (Київ) малюється цілою фігурою, окремої громади в нього немає.
      if (!local || area.uid == area.oblastUid || !_oblastGeosAsked.add(area.oblastUid)) {
        continue;
      }
      final oblastUid = area.oblastUid;
      widget.oblastGeoLoader(oblastUid).then(
        (geo) {
          if (mounted) {
            setState(() => _oblastGeos[oblastUid] = geo);
          }
        },
        onError: (Object _) {
          // Карти області немає: тривогу в громаді видно на екрані області.
        },
      );
    }
  }

  void _tickUpdates() => widget.updates?.tick();

  /// Збірка, про яку вже питали в цьому запуску: «Пізніше» не повторюється
  /// щоразу, а смужка з кнопкою «Оновити» лишається на карті.
  int? _offeredCode;

  /// Нова збірка — одразу вікно з пропозицією оновитися.
  void _offerUpdate() {
    final updates = widget.updates;
    if (updates == null || updates.stage != UpdateStage.available) {
      return;
    }
    final code = updates.newCode;
    if (code == null || code == _offeredCode) {
      return;
    }
    _offeredCode = code;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && updates.stage == UpdateStage.available) {
        UpdateDialog.show(context, updates);
      }
    });
  }

  @override
  void dispose() {
    widget.updates?.removeListener(_offerUpdate);
    widget.settings.removeListener(_onSettings);
    WidgetsBinding.instance.removeObserver(this);
    _live.removeListener(_loadHromadaShapes);
    _live.removeListener(_tickUpdates);
    _live.dispose();
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _openRegion(String oblastUid, {String? placeId}) async {
    final myPoint = _myPoint;
    // Поки відкрито екран області, карту у фоні не оновлюємо.
    _regionOpen = true;
    _live.stop();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RegionScreen(
          api: widget.api,
          settings: widget.settings,
          regionUid: oblastUid,
          clock: widget.clock,
          openLink: widget.openLink,
          feedBuilder: widget.feedBuilder,
          oblastGeoLoader: widget.oblastGeoLoader,
          initialPlaceId: placeId,
          // Позначка «ви тут» потрібна лише на карті своєї області.
          myPoint: myPoint != null && _geo?.oblastAt(myPoint) == oblastUid ? myPoint : null,
        ),
      ),
    );
    _regionOpen = false;
    if (mounted) {
      _live.start();
    }
  }

  /// Кнопка «Де я»: знаходить область за місцем телефона й відкриває її.
  /// Область визначається на телефоні; координати серверу не передаються.
  Future<void> _locate() async {
    final locator = widget.locator;
    final geo = _geo;
    if (locator == null || geo == null || _locating) {
      return;
    }
    setState(() => _locating = true);
    final result = await locator.locate();
    if (!mounted) {
      return;
    }
    setState(() => _locating = false);

    final point = result.point;
    if (point == null) {
      final failure = result.failure ?? LocateFailure.unavailable;
      final fixable = failure == LocateFailure.deniedForever || failure == LocateFailure.serviceOff;
      _say(locateFailureText(failure), settingsFor: fixable ? failure : null);
      return;
    }
    final oblastUid = geo.oblastAt(point);
    if (oblastUid == null) {
      _say(outsideMapText);
      return;
    }
    setState(() => _myPoint = point);
    await _openRegion(oblastUid);
  }

  void _say(String text, {LocateFailure? settingsFor}) {
    final locator = widget.locator;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: settingsFor == null || locator == null
              ? null
              : SnackBarAction(
                  label: 'Налаштування',
                  onPressed: () => locator.openSettings(settingsFor),
                ),
        ),
      );
  }

  void _showInfo(MapStatus? status) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => _InfoSheet(
        status: status,
        attribution: _geo?.attribution ?? '',
        openLink: widget.openLink,
        hasLocation: widget.locator != null,
      ),
    );
  }

  /// Місце, зайняте заголовком і нижньою смугою поверх карти.
  static const _mapInsets = EdgeInsets.fromLTRB(12, 112, 12, 104);

  /// Висота рядка «Моїх міст» під заголовком.
  static const _favoritesHeight = 48.0;

  @override
  Widget build(BuildContext context) {
    final palette = MapPalette.of(context);
    final updates = widget.updates;
    // Заголовок і нижня смуга лежать поверх карти на напівпрозорому тлі.
    final veil = palette.background.withValues(alpha: 0.82);
    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final geo = _geo;
            // Карта займає весь екран, тому її розмір не залежить від заголовка,
            // а положення країни й межі прокручування лишаються сталими.
            final fit = geo == null
                ? null
                : MapFit.of(
                    west: geo.west,
                    south: geo.south,
                    east: geo.east,
                    north: geo.north,
                    size: constraints.biggest,
                    padding: _hasFavorites
                        ? _mapInsets.copyWith(top: _mapInsets.top + _favoritesHeight)
                        : _mapInsets,
                  );
            return ListenableBuilder(
              listenable: _live,
              builder: (context, _) {
                final status = _live.value;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: geo == null || fit == null
                          ? const Center(child: CircularProgressIndicator())
                          : _UkraineMap(
                              // Після зміни розміру екрана карта вписується заново.
                              key: ValueKey((constraints.biggest, _hasFavorites)),
                              geo: geo,
                              status: status,
                              fit: fit,
                              controller: _mapController,
                              onOblastTap: _openRegion,
                              myPoint: _myPoint,
                              oblastGeos: _oblastGeos,
                              trustCalm: _live.calmTrusted,
                            ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ColoredBox(
                        color: veil,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Header(
                              status: status,
                              error: _live.error,
                              stale: _live.isStale,
                              receivedAt: _live.receivedAt,
                              onRefresh: _live.refresh,
                            ),
                            if (updates != null) UpdateBanner(updates: updates),
                            ListenableBuilder(
                              listenable: widget.settings,
                              builder: (context, _) => widget.settings.favorites.isEmpty
                                  ? const SizedBox.shrink()
                                  : FavoritesBar(
                                      favorites: widget.settings.favorites,
                                      status: status,
                                      trustCalm: _live.calmTrusted,
                                      onOpen: (f) => _openRegion(f.oblastUid, placeId: f.placeId),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              children: [
                                if (fit != null)
                                  IconButton(
                                    tooltip: 'Показати всю карту',
                                    icon: const Icon(Icons.zoom_out_map),
                                    onPressed: () => _mapController.move(fit.center, fit.zoom),
                                  ),
                                if (fit != null && widget.locator != null)
                                  IconButton(
                                    tooltip: 'Де я',
                                    icon: _locating
                                        ? const SizedBox.square(
                                            dimension: 20,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Icon(Icons.my_location),
                                    onPressed: _locating ? null : _locate,
                                  ),
                                const Spacer(),
                                IconButton(
                                  tooltip: 'Позначення та джерела',
                                  icon: const Icon(Icons.info_outline),
                                  onPressed: () => _showInfo(status),
                                ),
                                ThemeMenu(settings: widget.settings),
                              ],
                            ),
                          ),
                          ColoredBox(color: veil, child: const _Notice()),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// Рівень тривоги для міста з «Моїх міст» за даними карти: громада, район, область.
///
/// null — тривоги в місті немає; «unknown» — сказати не можна. Правило те саме, що
/// на екрані міста ([placeStatus]): «тривоги немає» лише тоді, коли відомі і громада,
/// і район міста, а кожну тривогу області вдалося віднести до певної місцевості.
String? favoriteLevel(MapStatus status, FavoritePlace place) {
  final oblast = status.oblasts.where((o) => o.uid == place.oblastUid).firstOrNull;
  if (oblast == null || oblast.coverage == null) {
    return 'unknown';
  }
  String? level;
  void take(String? value) {
    if (value != 'yellow' || level == null) {
      level = value == 'yellow' ? 'yellow' : 'red';
    }
  }

  if (oblast.coverage == Coverage.active) {
    take(oblast.alertLevel);
  }
  var reliable = place.hromadaUid != null && place.raionUid != null;
  for (final area in status.areas) {
    if (area.oblastUid != place.oblastUid) {
      continue;
    }
    // true — тривога в місті; false — точно деінде; null — невідомо.
    final bool? hit = switch (area.type) {
      'oblast' => true,
      'raion' => place.raionUid == null ? null : area.uid == place.raionUid,
      'hromada' => place.hromadaUid == null ? null : area.uid == place.hromadaUid,
      // Тип «city» має і регіон-місто (Київ), і окремі міста області (Харків).
      'city' when area.uid == place.oblastUid => true,
      'city' => place.hromadaUid == null ? null : area.uid == place.hromadaUid,
      _ => null,
    };
    if (hit == true) {
      take(area.alertLevel);
    } else if (hit == null) {
      reliable = false;
    }
  }
  if (level != null) {
    return level;
  }
  if (oblast.coverage == Coverage.none || reliable) {
    return null;
  }
  return 'unknown';
}

/// «Мої міста» на головному екрані: статус кожного міста одним натисканням.
class FavoritesBar extends StatelessWidget {
  const FavoritesBar({
    super.key,
    required this.favorites,
    required this.status,
    required this.onOpen,
    this.trustCalm = true,
  });

  final List<FavoritePlace> favorites;
  final MapStatus? status;

  /// false — дані застаріли: місто без тривоги — «статус невідомий», не ✓.
  final bool trustCalm;
  final ValueChanged<FavoritePlace> onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = MapPalette.of(context);
    final theme = Theme.of(context);
    return SizedBox(
      height: _MapScreenState._favoritesHeight,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        children: [
          for (final place in favorites)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Builder(
                builder: (context) {
                  final status = this.status;
                  final found = status == null ? 'unknown' : favoriteLevel(status, place);
                  final level = found == null && !trustCalm ? 'unknown' : found;
                  final (Color? dot, String words) = switch (level) {
                    'red' => (palette.red, 'тривога'),
                    'yellow' => (palette.yellow, 'тривога, жовтий рівень'),
                    'unknown' => (null, 'статус невідомий'),
                    _ => (null, 'тривоги немає'),
                  };
                  return Semantics(
                    label: '${place.name}: $words',
                    excludeSemantics: true,
                    button: true,
                    child: OutlinedButton.icon(
                      key: Key('favorite-${place.oblastUid}-${place.placeId}'),
                      onPressed: () => onOpen(place),
                      icon: dot == null
                          ? Icon(
                              level == 'unknown' ? Icons.help_outline : Icons.check_circle_outline,
                              size: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            )
                          : Icon(Icons.circle, size: 12, color: dot),
                      label: Text(place.name),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Назва, час даних і кількість областей із тривогою.
class _Header extends StatelessWidget {
  const _Header({
    required this.status,
    required this.error,
    required this.stale,
    required this.receivedAt,
    required this.onRefresh,
  });

  final MapStatus? status;
  final ApiException? error;
  final bool stale;
  final DateTime? receivedAt;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = MapPalette.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final status = this.status;
    final error = this.error;

    final String line;
    if (status != null) {
      line = 'Станом на ${formatClock(status.source.checkedAt)}';
    } else if (error != null) {
      line = errorTexts(error.kind).title;
    } else {
      line = 'Отримуємо дані…';
    }

    var yellow = 0;
    var red = 0;
    if (status != null) {
      for (final oblast in status.oblasts) {
        final coverage = oblast.coverage;
        if (coverage == null || coverage == Coverage.none) {
          continue;
        }
        if (oblast.alertLevel == 'yellow') {
          yellow++;
        } else {
          red++;
        }
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppMark(size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(appName, style: theme.textTheme.titleLarge),
                    Text(line, style: muted),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Оновити',
                icon: const Icon(Icons.refresh),
                onPressed: onRefresh,
              ),
            ],
          ),
          if (status == null && error != null)
            Padding(
              padding: const EdgeInsets.only(right: 12, top: 4),
              child: Text(errorTexts(error.kind).text, style: muted),
            ),
          if (status != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                _Counter(color: palette.yellow, count: yellow, label: 'жовтий рівень'),
                const SizedBox(width: 16),
                _Counter(color: palette.red, count: red, label: 'червоний рівень'),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    stale ? 'дані можуть бути застарілими' : 'областей із тривогою',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: stale ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.color, required this.count, required this.label});

  final Color color;
  final int count;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label: $count',
      excludeSemantics: true,
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text('$count', style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }
}

/// Коротке застереження під картою. Повний текст — у вікні «Позначення та джерела».
class _Notice extends StatelessWidget {
  const _Notice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(
        'Неофіційний застосунок. Не замінює сирени та «Повітряну тривогу». '
        'Натисніть на область, щоб побачити подробиці.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Карта: райони зафарбовано за рівнем тривоги, межі областей — зверху.
class _UkraineMap extends StatelessWidget {
  const _UkraineMap({
    super.key,
    required this.geo,
    required this.status,
    required this.fit,
    required this.controller,
    required this.onOblastTap,
    this.myPoint,
    this.oblastGeos = const {},
    this.trustCalm = true,
  });

  final GeoData geo;
  final MapStatus? status;

  /// false — дані застаріли: місця без тривоги лишаються без кольору («невідомо»).
  final bool trustCalm;
  final MapFit fit;
  final MapController controller;
  final ValueChanged<String> onOblastTap;

  /// Де телефон, якщо користувач натискав «Де я».
  final LatLng? myPoint;

  /// Завантажені карти областей: з них беруться фігури громад із тривогою.
  final Map<String, OblastGeo> oblastGeos;

  /// Громади й міста з власною тривогою, їхній рівень і область. Громада бере
  /// найвищий рівень: свій, свого району чи області, тому не «знижує» колір довкола себе.
  List<(Hromada, _Paint, String)> _alertedHromadas() {
    final status = this.status;
    if (status == null) {
      return const [];
    }
    final result = <(Hromada, _Paint, String)>[];
    for (final area in status.areas) {
      final hromada = oblastGeos[area.oblastUid]?.hromadaByUid(area.uid);
      if (hromada == null) {
        continue;
      }
      var paint = _levelPaint(area);
      final raionUid = hromada.raionUid;
      for (final wider in [
        if (raionUid != null) status.area(raionUid),
        status.area(area.oblastUid),
      ]) {
        if (wider != null && _levelPaint(wider).index > paint.index) {
          paint = _levelPaint(wider);
        }
      }
      result.add((hromada, paint, area.oblastUid));
    }
    return result;
  }

  /// Тривога без зазначеного рівня показується червоним.
  static _Paint _levelPaint(MapArea area) {
    return area.alertLevel == 'yellow' ? _Paint.yellow : _Paint.red;
  }

  /// Колір рівня у відтінку області: сусідні області одного рівня різняться відтінком.
  Color _color(MapPalette palette, _Paint paint, String oblastUid) {
    final shade = geo.shadeOf(oblastUid);
    return switch (paint) {
      _Paint.noData => palette.noData,
      _Paint.calm => palette.calmShades[shade],
      _Paint.yellow => palette.yellowShades[shade],
      _Paint.red => palette.redShades[shade],
    };
  }

  /// Колір підпису, що читається на фігурі.
  Color _textColor(MapPalette palette, GeoShape shape) {
    return switch (_paint(shape)) {
      _Paint.red => palette.onRedShades[geo.shadeOf(shape.oblastUid)],
      _Paint.yellow => const Color(0xFF4A3900),
      _Paint.calm || _Paint.noData => palette.label,
    };
  }

  /// Стан фігури. Без даних фігура лишається без кольору: це не «тривог немає».
  _Paint _paint(GeoShape shape) {
    final status = this.status;
    if (status == null) {
      return _Paint.noData;
    }
    final oblast = status.oblast(shape.oblastUid);
    if (oblast == null || oblast.coverage == null) {
      return _Paint.noData;
    }
    final uid = shape.uid;
    // Тривога на всю область поширюється на кожен її район.
    final area = (uid == null ? null : status.area(uid)) ?? status.area(shape.oblastUid);
    if (area == null) {
      return trustCalm ? _Paint.calm : _Paint.noData;
    }
    return _levelPaint(area);
  }

  /// Чи є в регіоні тривога. Для області досить тривоги в будь-якій її частині.
  bool _alerted(GeoShape shape) {
    if (shape.uid == shape.oblastUid) {
      final coverage = status?.oblast(shape.oblastUid)?.coverage;
      return coverage == Coverage.partial || coverage == Coverage.active;
    }
    return _paint(shape).index >= _Paint.yellow.index;
  }

  Color _fill(MapPalette palette, GeoShape shape) {
    return _color(palette, _paint(shape), shape.oblastUid);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MapPalette.of(context);
    final polygons = <Polygon>[
      for (final raion in geo.raions)
        for (final ring in raion.rings)
          Polygon(
            points: ring,
            color: _fill(palette, raion),
            borderColor: palette.shadedRaionBorder,
            borderStrokeWidth: 0.5,
          ),
      // Громади й міста з власною тривогою — поверх районів.
      for (final (hromada, paint, oblastUid) in _alertedHromadas())
        for (final part in hromada.parts)
          Polygon(
            points: part.outer,
            holePointsList: part.holes,
            color: _color(palette, paint, oblastUid),
            borderColor: palette.shadedRaionBorder,
            borderStrokeWidth: 0.5,
          ),
      // Межі областей — світла щілина між відтінками.
      for (final oblast in geo.oblasts)
        for (final ring in oblast.rings)
          Polygon(
            points: ring,
            color: oblast.solid ? _fill(palette, oblast) : null,
            borderColor: palette.shadedOblastBorder,
            borderStrokeWidth: 1.2,
          ),
    ];

    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: fit.center,
        initialZoom: fit.zoom,
        // Країна завжди вміщається на екрані й не відтягується вбік.
        minZoom: fit.zoom,
        maxZoom: 10,
        cameraConstraint: CameraConstraint.contain(
          bounds: LatLngBounds(fit.southWest, fit.northEast),
        ),
        backgroundColor: Colors.transparent,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onTap: (_, point) {
          final oblastUid = geo.oblastAt(point);
          if (oblastUid != null) {
            onOblastTap(oblastUid);
          }
        },
      ),
      children: [
        // Межі вже спрощено під час збирання файла карти, зі спільними ділянками
        // сусідніх фігур. Додаткове спрощення на екрані розводить сусідів
        // і лишає щілини, тому його вимкнено.
        PolygonLayer(polygons: polygons, simplificationTolerance: 0),
        _Labels(
          geo: geo,
          textColor: (shape) => _textColor(palette, shape),
          alerted: _alerted,
        ),
        if (myPoint case final point?)
          MarkerLayer(
            markers: [
              Marker(
                point: point,
                width: MyLocationDot.size,
                height: MyLocationDot.size,
                child: const MyLocationDot(),
              ),
            ],
          ),
      ],
    );
  }
}

/// Підписи: спершу області, після наближення — райони. Підписи, яким за цього
/// масштабу бракує місця, ховаються; регіони з тривогою підписуються першими.
class _Labels extends StatelessWidget {
  const _Labels({
    required this.geo,
    required this.textColor,
    required this.alerted,
  });

  final GeoData geo;
  final Color Function(GeoShape shape) textColor;
  final bool Function(GeoShape shape) alerted;

  static const _raionZoom = 7.2;

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.of(context).zoom;
    final showRaions = zoom >= _raionZoom;
    final fontSize = showRaions ? 10.0 : 9.0;
    final shapes = showRaions
        ? [...geo.raions, ...geo.oblasts.where((oblast) => oblast.solid)]
        : geo.oblasts;

    final labels = placeLabels<GeoShape>(
      [
        for (final shape in shapes)
          MapLabel(
            value: shape,
            text: shape.shortTitle,
            point: shape.label,
            priority: (alerted(shape) ? 1000 : 0) + shape.extent,
          ),
      ],
      zoom: zoom,
      fontSize: fontSize,
    );

    return MarkerLayer(
      markers: [
        for (final label in labels)
          Marker(
            point: label.point,
            width: labelSize(label.text, fontSize).width + 8,
            height: labelSize(label.text, fontSize).height + 2,
            child: IgnorePointer(
              child: Text(
                label.text,
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: showRaions ? FontWeight.w400 : FontWeight.w500,
                  height: 1.1,
                  color: textColor(label.value),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

enum _Paint { noData, calm, yellow, red }

/// Позначення кольорів, джерела даних і повне застереження.
class _InfoSheet extends StatelessWidget {
  const _InfoSheet({
    required this.status,
    required this.attribution,
    required this.openLink,
    required this.hasLocation,
  });

  final MapStatus? status;
  final String attribution;
  final LinkOpener openLink;

  /// Чи є в застосунку кнопка «Де я»: тоді пояснюємо, що відбувається з координатами.
  final bool hasLocation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = MapPalette.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final status = this.status;
    final sourceDisclaimer = status?.disclaimer;

    Widget legend(Color color, String text) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 16,
              height: 16,
              margin: const EdgeInsets.only(top: 2, right: 12),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: palette.oblastBorder),
              ),
            ),
            Expanded(child: Text(text)),
          ],
        ),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Позначення', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            legend(palette.red, 'Червоний рівень: ${levelMeaning('red')}'),
            legend(palette.yellow, 'Жовтий рівень: ${levelMeaning('yellow')}'),
            legend(palette.calm, 'Тривог немає'),
            legend(palette.noData, 'Статус невідомий: даних немає'),
            const SizedBox(height: 4),
            Text(
              'Сусідні області мають різні відтінки одного кольору, щоб межу між ними '
              'було видно. Темніший відтінок не означає вищого рівня.',
              key: const Key('map-shades-note'),
              style: muted,
            ),
            const SizedBox(height: 12),
            Text('Джерела', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            if (status != null)
              InkWell(
                onTap: status.source.url.isEmpty ? null : () => openLink(status.source.url),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'Статус тривог: ${status.source.name}',
                    style: const TextStyle(decoration: TextDecoration.underline),
                  ),
                ),
              ),
            if (attribution.isNotEmpty) Text('Межі регіонів: $attribution'),
            if (hasLocation) ...[
              const SizedBox(height: 12),
              Text('Геолокація', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text(locationNote),
            ],
            if (sourceDisclaimer != null) ...[
              const SizedBox(height: 8),
              Text(sourceDisclaimer, style: muted),
            ],
            const SizedBox(height: 12),
            Text(disclaimerText, style: muted),
          ],
        ),
      ),
    );
  }
}
