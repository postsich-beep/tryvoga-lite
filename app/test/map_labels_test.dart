import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:chutky/geo/geo_data.dart';
import 'package:chutky/ui/map_labels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

List<Rect> boxes(List<MapLabel<String>> labels, double zoom, double fontSize) {
  return [
    for (final label in labels)
      Rect.fromCenter(
        center: worldPixel(label.point, zoom),
        width: labelSize(label.text, fontSize).width,
        height: labelSize(label.text, fontSize).height,
      ),
  ];
}

void main() {
  test('проєкція: схід правіше, північ вище, масштаб подвоює відстань', () {
    final lviv = worldPixel(const LatLng(49.84, 24.03), 6);
    final kyiv = worldPixel(const LatLng(50.45, 30.52), 6);

    expect(kyiv.dx, greaterThan(lviv.dx));
    expect(kyiv.dy, lessThan(lviv.dy));
    final closer = worldPixel(const LatLng(50.45, 30.52), 7);
    expect(closer.dx, closeTo(kyiv.dx * 2, 0.001));
  });

  test('із двох підписів, що накладаються, лишається важливіший', () {
    final labels = [
      const MapLabel(value: 'a', text: 'Тернопільська', point: LatLng(49.5, 25.6), priority: 1),
      const MapLabel(value: 'b', text: 'Хмельницька', point: LatLng(49.5, 25.7), priority: 5),
      const MapLabel(value: 'c', text: 'Харківська', point: LatLng(49.9, 36.2), priority: 0),
    ];

    final placed = placeLabels(labels, zoom: 5, fontSize: 9);

    expect([for (final label in placed) label.value], ['b', 'c']);
  });

  test('після наближення місця вистачає всім', () {
    final labels = [
      const MapLabel(value: 'a', text: 'Тернопільська', point: LatLng(49.5, 25.6), priority: 1),
      const MapLabel(value: 'b', text: 'Хмельницька', point: LatLng(49.4, 27.0), priority: 5),
    ];

    expect(placeLabels(labels, zoom: 4, fontSize: 9), hasLength(1));
    expect(placeLabels(labels, zoom: 8, fontSize: 9), hasLength(2));
  });

  test('на справжній карті підписи областей не накладаються', () {
    final geo = GeoData.fromJson(jsonDecode(File(GeoData.assetPath).readAsStringSync()));
    final labels = [
      for (final oblast in geo.oblasts)
        MapLabel(
          value: oblast.oblastUid,
          text: oblast.shortTitle,
          point: oblast.label,
          priority: oblast.extent,
        ),
    ];

    for (final zoom in [4.5, 5.0, 6.0, 7.0]) {
      final placed = placeLabels(labels, zoom: zoom, fontSize: 9);
      final rects = boxes(placed, zoom, 9);
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          expect(rects[i].overlaps(rects[j]), isFalse);
        }
      }
      expect(placed, isNotEmpty);
    }
    // Що ближче, то більше підписів уміщається.
    expect(
      placeLabels(labels, zoom: 7, fontSize: 9).length,
      greaterThan(placeLabels(labels, zoom: 4.5, fontSize: 9).length),
    );
  });
}
