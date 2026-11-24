import 'dart:math' as math;

import 'package:flutter/painting.dart';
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

/// Точка за положенням у світових пікселях: дія, обернена до [worldPixel].
LatLng worldPoint(Offset pixel, double zoom) {
  final scale = 256 * math.pow(2, zoom).toDouble();
  final mercator = math.pi * (1 - 2 * pixel.dy / scale);
  final latitude = math.atan((math.exp(mercator) - math.exp(-mercator)) / 2);
  return LatLng(latitude * 180 / math.pi, pixel.dx / scale * 360 - 180);
}

/// Як показати країну на екрані певного розміру.
class MapFit {
  const MapFit({
    required this.center,
    required this.zoom,
    required this.southWest,
    required this.northEast,
  });

  /// Вписує прямокутник у вільну частину екрана: [padding] — місце, зайняте
  /// заголовком і кнопками поверх карти.
  ///
  /// Межі для прокручування — ділянка, яку видно за цього масштабу, з невеликим
  /// запасом. Карту не можна віддалити далі чи відтягнути вбік: країна лишається
  /// на місці, а пересувати карту можна після наближення.
  factory MapFit.of({
    required double west,
    required double south,
    required double east,
    required double north,
    required Size size,
    EdgeInsets padding = const EdgeInsets.all(12),
  }) {
    final topLeft = worldPixel(LatLng(north, west), 0);
    final bottomRight = worldPixel(LatLng(south, east), 0);
    final free = padding.deflateRect(Offset.zero & size);
    final scale = math.min(
      math.max(free.width, 1) / (bottomRight.dx - topLeft.dx),
      math.max(free.height, 1) / (bottomRight.dy - topLeft.dy),
    );
    // Середина країни має опинитися в середині вільної частини екрана,
    // тому центр карти зсунуто на різницю між серединами.
    final shift = (size.center(Offset.zero) - free.center) / scale;
    final middle =
        Offset((topLeft.dx + bottomRight.dx) / 2, (topLeft.dy + bottomRight.dy) / 2) + shift;
    // Половина видимої ділянки у світових пікселях нульового масштабу, із запасом 4 %.
    final half = Offset(size.width / scale / 2, size.height / scale / 2) * 1.04;
    return MapFit(
      center: worldPoint(middle, 0),
      zoom: math.log(scale) / math.ln2,
      southWest: worldPoint(Offset(middle.dx - half.dx, middle.dy + half.dy), 0),
      northEast: worldPoint(Offset(middle.dx + half.dx, middle.dy - half.dy), 0),
    );
  }

  final LatLng center;
  final double zoom;
  final LatLng southWest;
  final LatLng northEast;
}
