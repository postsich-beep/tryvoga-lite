import 'dart:math' as math;
import 'dart:ui';

import 'package:latlong2/latlong.dart';

/// Підпис на карті: текст, точка й важливість.
class MapLabel<T> {
  const MapLabel({
    required this.value,
    required this.text,
    required this.point,
    required this.priority,
  });

  final T value;
  final String text;
  final LatLng point;

  /// Що більше число, то раніше підпис отримує місце.
  final double priority;
}

/// Розмір підпису на екрані: оцінка за кількістю літер.
Size labelSize(String text, double fontSize) {
  return Size(text.length * fontSize * 0.58 + 4, fontSize * 1.35);
}

/// Положення точки у світових пікселях проєкції Меркатора для цього масштабу.
Offset worldPixel(LatLng point, double zoom) {
  final scale = 256 * math.pow(2, zoom).toDouble();
  final sin = math.sin(point.latitude * math.pi / 180).clamp(-0.9999, 0.9999);
  return Offset(
    (point.longitude + 180) / 360 * scale,
    (0.5 - math.log((1 + sin) / (1 - sin)) / (4 * math.pi)) * scale,
  );
}

/// Вибирає підписи, які не накладаються один на одного за цього масштабу.
/// Важливіші підписи отримують місце першими; решта з'являється після наближення.
List<MapLabel<T>> placeLabels<T>(
  Iterable<MapLabel<T>> labels, {
  required double zoom,
  required double fontSize,
}) {
  final sorted = labels.toList()..sort((a, b) => b.priority.compareTo(a.priority));
  final placed = <MapLabel<T>>[];
  final boxes = <Rect>[];
  for (final label in sorted) {
    final size = labelSize(label.text, fontSize);
    final box = Rect.fromCenter(
      center: worldPixel(label.point, zoom),
      width: size.width,
      height: size.height,
    );
    if (boxes.any(box.overlaps)) {
      continue;
    }
    placed.add(label);
    boxes.add(box);
  }
  return placed;
}
