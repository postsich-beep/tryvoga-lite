import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

/// Область або район на карті.
class GeoShape {
  GeoShape({
    required this.uid,
    required this.oblastUid,
    required this.title,
    required this.label,
    required this.rings,
    this.solid = false,
  });

  /// Ідентифікатор регіону на сервері. null, якщо джерело тривог такого району не знає.
  final String? uid;

  /// Область, до якої належить фігура (для області — її власний ідентифікатор).
  final String oblastUid;
  final String title;

  /// Точка для підпису.
  final LatLng label;

  /// Зовнішні контури фігури.
  final List<List<LatLng>> rings;

  /// Область без районів на карті (місто, Крим): зафарбовується цілою.
  final bool solid;

  /// Площа прямокутника навколо фігури, у квадратних градусах: для порядку підписів.
  late final double extent = _extent();

  double _extent() {
    var west = 180.0;
    var east = -180.0;
    var south = 90.0;
    var north = -90.0;
    for (final ring in rings) {
      for (final point in ring) {
        west = point.longitude < west ? point.longitude : west;
        east = point.longitude > east ? point.longitude : east;
        south = point.latitude < south ? point.latitude : south;
        north = point.latitude > north ? point.latitude : north;
      }
    }
    return (east - west) * (north - south);
  }

  /// Коротка назва для підпису: без слів «область» і «район».
  String get shortTitle {
    return switch (title) {
      'Автономна Республіка Крим' => 'Крим',
      _ => title
          .replaceFirst(' область', '')
          .replaceFirst(' район', '')
          .replaceFirst('м. ', ''),
    };
  }

  bool contains(LatLng point) {
    for (final ring in rings) {
      if (_inRing(ring, point)) {
        return true;
      }
    }
    return false;
  }

  /// Чи лежить точка всередині контуру: метод променя.
  static bool _inRing(List<LatLng> ring, LatLng point) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i];
      final b = ring[j];
      final crosses = (a.latitude > point.latitude) != (b.latitude > point.latitude);
      if (crosses) {
        final x =
            (b.longitude - a.longitude) *
                (point.latitude - a.latitude) /
                (b.latitude - a.latitude) +
            a.longitude;
        if (point.longitude < x) {
          inside = !inside;
        }
      }
    }
    return inside;
  }
}

/// Межі областей і районів України. Дані © учасники OpenStreetMap (ODbL).
class GeoData {
  GeoData({
    required this.oblasts,
    required this.raions,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
    required this.attribution,
  });

  factory GeoData.fromJson(Object? data) {
    if (data is! Map<String, dynamic>) {
      throw const FormatException('карта: очікувався об\'єкт');
    }
    final bounds = _numbers(data['bounds'], 'bounds');
    if (bounds.length != 4) {
      throw const FormatException('bounds: очікувалося чотири числа');
    }
    return GeoData(
      oblasts: _shapes(data['oblasts'], 'oblasts'),
      raions: _shapes(data['raions'], 'raions'),
      west: bounds[0],
      south: bounds[1],
      east: bounds[2],
      north: bounds[3],
      attribution: data['attribution'] is String ? data['attribution'] as String : '',
    );
  }

  static const assetPath = 'assets/geo/ukraine.json';

  static Future<GeoData> load() async {
    return GeoData.fromJson(jsonDecode(await rootBundle.loadString(assetPath)));
  }

  final List<GeoShape> oblasts;
  final List<GeoShape> raions;
  final double south;
  final double west;
  final double north;
  final double east;
  final String attribution;

  /// Область, у яку потрапляє точка, або null, якщо точка поза картою.
  String? oblastAt(LatLng point) {
    // Спершу міста, які лежать усередині областей (Київ у Київській області).
    for (final oblast in oblasts) {
      if (oblast.solid && oblast.contains(point)) {
        return oblast.oblastUid;
      }
    }
    for (final raion in raions) {
      if (raion.contains(point)) {
        return raion.oblastUid;
      }
    }
    for (final oblast in oblasts) {
      if (oblast.contains(point)) {
        return oblast.oblastUid;
      }
    }
    return null;
  }

  static List<double> _numbers(Object? value, String what) {
    if (value is! List<Object?>) {
      throw FormatException('$what: очікувався список чисел');
    }
    return [
      for (final item in value)
        if (item is num) item.toDouble() else throw FormatException('$what: очікувалося число'),
    ];
  }

  static List<GeoShape> _shapes(Object? value, String what) {
    if (value is! List<Object?>) {
      throw FormatException('$what: очікувався список');
    }
    return [for (final item in value) _shape(item, what)];
  }

  static GeoShape _shape(Object? value, String what) {
    if (value is! Map<String, dynamic>) {
      throw FormatException('$what: очікувався об\'єкт');
    }
    final uid = value['uid'];
    final oblast = value['oblast'];
    final title = value['title'];
    final rawRings = value['rings'];
    if ((uid != null && uid is! String) ||
        oblast is! String ||
        title is! String ||
        rawRings is! List<Object?>) {
      throw FormatException('$what: неочікуваний формат фігури');
    }
    final label = _numbers(value['label'], 'label');
    if (label.length != 2) {
      throw const FormatException('label: очікувалося два числа');
    }
    final rings = <List<LatLng>>[];
    for (final rawRing in rawRings) {
      final flat = _numbers(rawRing, 'rings');
      if (flat.length < 6 || flat.length.isOdd) {
        throw const FormatException('rings: неочікувана довжина контуру');
      }
      rings.add([
        for (var i = 0; i < flat.length; i += 2) LatLng(flat[i + 1], flat[i]),
      ]);
    }
    return GeoShape(
      uid: uid as String?,
      oblastUid: oblast,
      title: title,
      label: LatLng(label[1], label[0]),
      rings: rings,
      solid: value['solid'] == true,
    );
  }
}
