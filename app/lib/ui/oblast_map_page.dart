import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../geo/oblast_geo.dart';
import '../state/hromada_place.dart';
import '../state/place_status.dart';
import '../state/region_controller.dart';
import 'oblast_map.dart';

/// Карта області на весь екран: збільшення двома пальцями й вибір громади.
///
/// Перше натискання обводить громаду й показує внизу її назву та статус;
/// кнопка «Відкрити» веде на екран громади з каналами. Так легко влучити
/// в невелику громаду навіть на телефоні.
class OblastMapPage extends StatefulWidget {
  const OblastMapPage({
    super.key,
    required this.geo,
    required this.title,
    required this.controller,
    required this.onOpen,
    this.myPoint,
  });

  final OblastGeo geo;
  final String title;
  final RegionController controller;
  final ValueChanged<Hromada> onOpen;
  final LatLng? myPoint;

  /// Наскільки можна наблизити карту.
  static const maxScale = 12.0;

  @override
  State<OblastMapPage> createState() => _OblastMapPageState();
}

class _OblastMapPageState extends State<OblastMapPage> {
  Hromada? _selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title.isEmpty ? 'Карта області' : widget.title)),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final alerts = widget.controller.status?.alerts ?? const [];
          final onMap = OblastAlerts(widget.geo, alerts);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => InteractiveViewer(
                    key: const Key('oblast-map-viewer'),
                    maxScale: OblastMapPage.maxScale,
                    child: SizedBox(
                      width: box.maxWidth,
                      height: box.maxHeight,
                      child: Center(
                        child: OblastMap(
                          geo: widget.geo,
                          alerts: onMap,
                          myPoint: widget.myPoint,
                          maxHeight: box.maxHeight,
                          selectedUid: _selected?.uid,
                          trustCalm: widget.controller.calmTrusted,
                          onHromadaTap: (hromada) => setState(() => _selected = hromada),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                  child: _selected == null
                      ? Text(
                          'Збільште карту двома пальцями й натисніть на громаду. '
                          'Кожне село входить у свою громаду.',
                          style: theme.textTheme.bodyMedium,
                        )
                      : _Selection(
                          geo: widget.geo,
                          hromada: _selected!,
                          controller: widget.controller,
                          onOpen: () => widget.onOpen(_selected!),
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Вибрана громада: назва, район, статус і кнопка її екрана.
class _Selection extends StatelessWidget {
  const _Selection({
    required this.geo,
    required this.hromada,
    required this.controller,
    required this.onOpen,
  });

  final OblastGeo geo;
  final Hromada hromada;
  final RegionController controller;
  final VoidCallback onOpen;

  String? _statusLine() {
    final status = controller.status;
    final place = placeForHromada(geo, hromada, controller.places);
    if (status == null || place == null) {
      return null;
    }
    final result = placeStatus(status, place);
    if (result.alert) {
      return result.level == 'yellow' ? 'Тривога · жовта' : 'Тривога';
    }
    return result.reliable ? 'Тривоги немає' : 'Тривога в частині області';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raion = geo.raions.where((r) => r.uid != null && r.uid == hromada.raionUid).firstOrNull;
    final line = [?_statusLine(), ?raion?.title].join(' · ');
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(hromada.title, style: theme.textTheme.titleMedium),
              if (line.isNotEmpty)
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        FilledButton.tonal(
          key: const Key('oblast-map-open'),
          onPressed: hromada.uid == null ? null : onOpen,
          child: const Text('Відкрити'),
        ),
      ],
    );
  }
}
