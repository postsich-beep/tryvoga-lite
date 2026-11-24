import 'dart:convert';
import 'dart:io';

import 'package:chutky/geo/geo_data.dart';
import 'package:chutky/ui/map_labels.dart';
import 'package:flutter/painting.dart';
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

  test('обернена проєкція повертає ту саму точку', () {
    const kyiv = LatLng(50.45, 30.52);

    final back = worldPoint(worldPixel(kyiv, 5.3), 5.3);

    expect(back.latitude, closeTo(kyiv.latitude, 1e-9));
    expect(back.longitude, closeTo(kyiv.longitude, 1e-9));
  });

  test('карта вписується в екран і не відтягується вбік', () {
    const size = Size(393, 700);
    final fit = MapFit.of(west: 22.14, south: 44.18, east: 40.23, north: 52.38, size: size);

    // Центр карти — середина країни.
    expect(fit.center.longitude, closeTo((22.14 + 40.23) / 2, 1e-6));
    expect(fit.center.latitude, inInclusiveRange(48.0, 48.8));

    // Країна займає всю ширину екрана за винятком полів.
    final left = worldPixel(const LatLng(48, 22.14), fit.zoom);
    final right = worldPixel(const LatLng(48, 40.23), fit.zoom);
    expect(right.dx - left.dx, closeTo(393 - 24, 0.001));

    // Межі прокручування трохи більші за екран, тож за цього масштабу карту
    // майже неможливо зрушити.
    final southWest = worldPixel(fit.southWest, fit.zoom);
    final northEast = worldPixel(fit.northEast, fit.zoom);
    expect(northEast.dx - southWest.dx, closeTo(393 * 1.04, 0.001));
    expect(southWest.dy - northEast.dy, closeTo(700 * 1.04, 0.001));
    expect(fit.southWest.latitude, lessThan(44.18));
    expect(fit.northEast.latitude, greaterThan(52.38));
  });

  test('карта вписується у вільну частину екрана під заголовком', () {
    const size = Size(393, 800);
    const padding = EdgeInsets.fromLTRB(12, 112, 12, 104);
    final fit = MapFit.of(
      west: 22.14,
      south: 44.18,
      east: 40.23,
      north: 52.38,
      size: size,
      padding: padding,
    );

    // Положення точок на екрані: центр карти відповідає центру екрана.
    final origin = worldPixel(fit.center, fit.zoom) - size.center(Offset.zero);
    final topLeft = worldPixel(const LatLng(52.38, 22.14), fit.zoom) - origin;
    final bottomRight = worldPixel(const LatLng(44.18, 40.23), fit.zoom) - origin;

    // Країна займає ширину між полями й стоїть посередині вільної частини.
    expect(topLeft.dx, closeTo(12, 0.001));
    expect(bottomRight.dx, closeTo(393 - 12, 0.001));
    expect(topLeft.dy, greaterThan(112));
    expect(bottomRight.dy, lessThan(800 - 104));
    expect(
      (topLeft.dy + bottomRight.dy) / 2,
      closeTo((112 + (800 - 104)) / 2, 0.001),
    );
  });

  test('на широкому екрані карту обмежує висота', () {
    final fit = MapFit.of(
      west: 22.14,
      south: 44.18,
      east: 40.23,
      north: 52.38,
      size: const Size(1200, 400),
    );

    final top = worldPixel(const LatLng(52.38, 30), fit.zoom);
    final bottom = worldPixel(const LatLng(44.18, 30), fit.zoom);
    expect(bottom.dy - top.dy, closeTo(400 - 24, 0.001));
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
