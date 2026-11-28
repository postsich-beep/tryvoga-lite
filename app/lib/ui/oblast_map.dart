import 'dart:math' as math;

// У latlong2 є власний клас Path: потрібна лише точка, а Path тут — контур для малювання.
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../geo/oblast_geo.dart';
import 'location_dot.dart';
import 'map_labels.dart';
import 'map_palette.dart';

/// Колір фігури на карті області.
enum AlertPaint { calm, yellow, red }

/// Де в області діє тривога: розклад чинних тривог за районами й громадами.
class OblastAlerts {
  OblastAlerts(OblastGeo geo, List<AlertItem> alerts) {
    final known = <String>{
      for (final raion in geo.raions) ?raion.uid,
      for (final hromada in geo.hromadas) ?hromada.uid,
    };
    for (final alert in alerts) {
      final uid = alert.locationUid;
      // Тривога без зазначеного рівня показується червоним, як на карті країни.
      final paint = alert.alertLevel == 'yellow' ? AlertPaint.yellow : AlertPaint.red;
      if (alert.locationType == 'oblast' || uid == geo.oblastUid) {
        _whole = _stronger(_whole, paint);
      } else if (uid != null && known.contains(uid)) {
        _byUid[uid] = _stronger(_byUid[uid] ?? AlertPaint.calm, paint);
      } else {
        offMap.add(alert);
      }
    }
  }

  final Map<String, AlertPaint> _byUid = {};

  AlertPaint _whole = AlertPaint.calm;

  /// Тривога на всю область.
  AlertPaint get whole => _whole;

  /// Тривоги в локаціях, яких на карті немає: їх називає підпис під картою.
  final List<AlertItem> offMap = [];

  /// Колір громади: найвищий рівень серед тривог у ній самій, її районі й області.
  AlertPaint hromada(Hromada hromada) {
    return _stronger(_stronger(whole, _at(hromada.raionUid)), _at(hromada.uid));
  }

  /// Тривога в цілому районі: тривога району або всієї області.
  AlertPaint raion(OblastRaion raion) => _stronger(whole, _at(raion.uid));

  AlertPaint _at(String? uid) => (uid == null ? null : _byUid[uid]) ?? AlertPaint.calm;

  static AlertPaint _stronger(AlertPaint a, AlertPaint b) => a.index >= b.index ? a : b;
}

/// Як карта області лягає на прямокутник: проєкція Меркатора, як на карті країни.
class OblastProjection {
  const OblastProjection._(this.zoom, this._origin);

  /// Вписує область у прямокутник [size] з полями [padding] і ставить її посередині.
  factory OblastProjection.fit(OblastGeo geo, Size size, {double padding = 6}) {
    final topLeft = worldPixel(LatLng(geo.north, geo.west), 0);
    final bottomRight = worldPixel(LatLng(geo.south, geo.east), 0);
    final scale = math.min(
      math.max(size.width - 2 * padding, 1) / (bottomRight.dx - topLeft.dx),
      math.max(size.height - 2 * padding, 1) / (bottomRight.dy - topLeft.dy),
    );
    final middle = (topLeft + bottomRight) / 2 * scale;
    return OblastProjection._(math.log(scale) / math.ln2, middle - size.center(Offset.zero));
  }

  /// Масштаб у тих самих одиницях, що й на карті країни.
  final double zoom;
  final Offset _origin;

  /// Точка на екрані.
  Offset point(LatLng point) => worldPixel(point, zoom) - _origin;

  /// Місце на карті під точкою екрана: обернена проєкція Меркатора.
  LatLng latLngAt(Offset screen) {
    final world = screen + _origin;
    final scale = 256 * math.pow(2, zoom).toDouble();
    final k = (0.5 - world.dy / scale) * 4 * math.pi;
    final sin = (math.exp(k) - 1) / (math.exp(k) + 1);
    return LatLng(math.asin(sin) * 180 / math.pi, world.dx / scale * 360 - 180);
  }

  /// Ширина області, поділена на її висоту.
  static double aspect(OblastGeo geo) {
    final topLeft = worldPixel(LatLng(geo.north, geo.west), 0);
    final bottomRight = worldPixel(LatLng(geo.south, geo.east), 0);
    return (bottomRight.dx - topLeft.dx) / (bottomRight.dy - topLeft.dy);
  }
}

/// Невелика карта області: громади зафарбовано за рівнем тривоги.
class OblastMap extends StatelessWidget {
  const OblastMap({
    super.key,
    required this.geo,
    required this.alerts,
    this.maxHeight = 200,
    this.myPoint,
    this.onHromadaTap,
    this.selectedUid,
    this.trustCalm = true,
  });

  /// false — дані застаріли: громади без тривоги лишаються без кольору («невідомо»).
  final bool trustCalm;

  /// Натискання на громаду. null — карта лише показує.
  final ValueChanged<Hromada>? onHromadaTap;

  /// Громада, обведена на карті (вибрана на повноекранній карті).
  final String? selectedUid;

  final OblastGeo geo;
  final OblastAlerts alerts;

  /// Де телефон, якщо користувач натискав «Де я».
  final LatLng? myPoint;

  /// Карта лишається невисокою, щоб під нею одразу було видно канали.
  final double maxHeight;

  static const _fontSize = 10.0;
  static const _padding = 6.0;

  /// Розмір карти для місця завширшки [maxWidth]: область займає його повністю
  /// або стає вужчою, якщо впирається у висоту. Тоді поруч лишається місце для назв.
  static Size sizeFor(OblastGeo geo, double maxWidth, {double maxHeight = 200}) {
    final aspect = OblastProjection.aspect(geo);
    final height = (maxWidth / aspect).clamp(110.0, maxHeight);
    final width = math.min(maxWidth, (height - 2 * _padding) * aspect + 2 * _padding);
    return Size(width, height);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MapPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = sizeFor(geo, width, maxHeight: maxHeight).height;
        final size = Size(width, height);
        final projection = OblastProjection.fit(geo, size, padding: _padding);
        final bounds = Offset.zero & size;
        final myPoint = this.myPoint;
        final me = myPoint == null ? null : projection.point(myPoint);

        final labels = placeLabels<OblastRaion>(
          [
            for (final raion in geo.raions)
              MapLabel(
                value: raion,
                text: raion.shortTitle,
                point: raion.label,
                // Райони з тривогою підписуються першими.
                priority: alerts.raion(raion).index * 1000.0 - raion.shortTitle.length,
              ),
          ],
          zoom: projection.zoom,
          fontSize: _fontSize,
        );

        final onTap = onHromadaTap;
        final map = SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  size: size,
                  painter: OblastPainter(
                    geo: geo,
                    alerts: alerts,
                    projection: projection,
                    palette: palette,
                    selectedUid: selectedUid,
                    trustCalm: trustCalm,
                  ),
                ),
              ),
              for (final label in labels)
                if (_box(projection, label) case final box when _inside(bounds, box))
                  Positioned.fromRect(
                    rect: box,
                    child: IgnorePointer(
                      child: Center(
                        child: Text(
                          label.text,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: TextStyle(
                            fontSize: _fontSize,
                            height: 1.1,
                            color: _textColor(palette, alerts.raion(label.value)),
                          ),
                        ),
                      ),
                    ),
                  ),
              if (me != null && bounds.contains(me))
                Positioned(
                  left: me.dx - MyLocationDot.size / 2,
                  top: me.dy - MyLocationDot.size / 2,
                  child: const MyLocationDot(),
                ),
            ],
          ),
        );
        if (onTap == null) {
          return map;
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final hromada = geo.hromadaAt(projection.latLngAt(details.localPosition));
            if (hromada != null) {
              onTap(hromada);
            }
          },
          child: map,
        );
      },
    );
  }

  static Rect _box(OblastProjection projection, MapLabel<OblastRaion> label) {
    final size = labelSize(label.text, _fontSize);
    return Rect.fromCenter(
      center: projection.point(label.point),
      width: size.width + 8,
      height: size.height + 2,
    );
  }

  static bool _inside(Rect bounds, Rect box) {
    return box.left >= bounds.left &&
        box.right <= bounds.right &&
        box.top >= bounds.top &&
        box.bottom <= bounds.bottom;
  }

  /// На районі з тривогою колір тексту добирається до фону.
  static Color _textColor(MapPalette palette, AlertPaint paint) {
    return switch (paint) {
      AlertPaint.red => Colors.white,
      AlertPaint.yellow => const Color(0xFF4A3900),
      AlertPaint.calm => palette.label,
    };
  }
}

/// Малює громади й межі районів.
class OblastPainter extends CustomPainter {
  OblastPainter({
    required this.geo,
    required this.alerts,
    required this.projection,
    required this.palette,
    this.selectedUid,
    this.trustCalm = true,
  });

  final OblastGeo geo;
  final OblastAlerts alerts;
  final OblastProjection projection;
  final MapPalette palette;
  final String? selectedUid;
  final bool trustCalm;

  /// Колір заливки громади.
  Color fill(Hromada hromada) {
    return switch (alerts.hromada(hromada)) {
      AlertPaint.calm => trustCalm ? palette.calm : palette.noData,
      AlertPaint.yellow => palette.yellow,
      AlertPaint.red => palette.red,
    };
  }

  Path _path(List<List<LatLng>> rings) {
    // Правило парності: внутрішній контур вирізає з громади ту, що лежить усередині.
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in rings) {
      path.addPolygon([for (final point in ring) projection.point(point)], true);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final hromadaBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..strokeJoin = StrokeJoin.round
      ..color = palette.raionBorder;
    final raionBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeJoin = StrokeJoin.round
      ..color = palette.oblastBorder;

    final paths = [for (final hromada in geo.hromadas) _path(hromada.rings)];
    for (var i = 0; i < paths.length; i++) {
      canvas.drawPath(paths[i], Paint()..color = fill(geo.hromadas[i]));
    }
    for (final path in paths) {
      canvas.drawPath(path, hromadaBorder);
    }
    for (final raion in geo.raions) {
      canvas.drawPath(_path(raion.rings), raionBorder);
    }
    final selected = selectedUid;
    if (selected != null) {
      for (var i = 0; i < paths.length; i++) {
        if (geo.hromadas[i].uid == selected) {
          canvas.drawPath(
            paths[i],
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.5
              ..strokeJoin = StrokeJoin.round
              ..color = palette.label,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(OblastPainter oldDelegate) {
    return oldDelegate.geo != geo ||
        oldDelegate.alerts != alerts ||
        oldDelegate.palette != palette ||
        oldDelegate.projection != projection ||
        oldDelegate.selectedUid != selectedUid;
  }
}
