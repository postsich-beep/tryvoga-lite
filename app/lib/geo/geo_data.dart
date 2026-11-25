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

  /// Скільки відтінків має кожен рівень на карті країни.
  static const shadeCount = 3;

  /// Сусідні області: для кожної — сусіди й довжина спільної межі в точках контуру.
  /// Межі в файлі карти спільні, тож сусіди мають однакові точки. Місто всередині
  /// області без спільних точок (Київ) вважається сусідом області довкола.
  late final Map<String, Map<String, int>> oblastBorders = _oblastBorders();

  /// Відтінок кожної області, від 0 до [shadeCount] − 1: сусіди з довгою спільною
  /// межею мають різні відтінки, тож області однакового рівня не зливаються.
  /// Відтінок 0 займає найбільшу площу — це основний колір рівня.
  late final Map<String, int> oblastShades = _oblastShades();

  /// Відтінок області; невідома область має основний.
  int shadeOf(String oblastUid) => oblastShades[oblastUid] ?? 0;

  Map<String, Map<String, int>> _oblastBorders() {
    final owners = <(double, double), List<int>>{};
    for (var index = 0; index < oblasts.length; index++) {
      for (final ring in oblasts[index].rings) {
        for (final point in ring) {
          final list = owners.putIfAbsent((point.latitude, point.longitude), () => []);
          if (list.isEmpty || list.last != index) {
            list.add(index);
          }
        }
      }
    }
    final shared = <(int, int), int>{};
    for (final list in owners.values) {
      final unique = list.toSet().toList()..sort();
      for (var i = 0; i < unique.length; i++) {
        for (var j = i + 1; j < unique.length; j++) {
          final pair = (unique[i], unique[j]);
          shared[pair] = (shared[pair] ?? 0) + 1;
        }
      }
    }
    final borders = {for (final oblast in oblasts) oblast.oblastUid: <String, int>{}};
    void link(int a, int b, int length) {
      borders[oblasts[a].oblastUid]![oblasts[b].oblastUid] = length;
      borders[oblasts[b].oblastUid]![oblasts[a].oblastUid] = length;
    }

    shared.forEach((pair, length) {
      // Одна спільна точка — це дотик кутами, а не межа.
      if (length >= 2) {
        link(pair.$1, pair.$2, length);
      }
    });
    for (var index = 0; index < oblasts.length; index++) {
      final city = oblasts[index];
      if (!city.solid || borders[city.oblastUid]!.isNotEmpty) {
        continue;
      }
      for (var other = 0; other < oblasts.length; other++) {
        if (other != index && oblasts[other].contains(city.label)) {
          link(index, other, 1);
        }
      }
    }
    return borders;
  }

  /// Розфарбовування сусідів у [shadeCount] відтінки. Областей кілька десятків,
  /// тож перебір із відсіканням швидко знаходить варіант, де однаковий відтінок
  /// мають лише сусіди з найкоротшими межами (на всій карті країни без цього не
  /// обійтися: довкола Дніпропетровської області непарне кільце сусідів).
  Map<String, int> _oblastShades() {
    final count = oblasts.length;
    final index = {for (var i = 0; i < count; i++) oblasts[i].oblastUid: i};
    final weights = [
      for (final oblast in oblasts)
        {
          for (final entry in oblastBorders[oblast.oblastUid]!.entries)
            if (index[entry.key] case final other?) other: entry.value,
        },
    ];
    int total(int node) => weights[node].values.fold(0, (sum, length) => sum + length);
    final order = List<int>.generate(count, (i) => i)
      ..sort((a, b) {
        final byLength = total(b).compareTo(total(a));
        return byLength != 0 ? byLength : a.compareTo(b);
      });
    int conflict(List<int> colours, int node, int colour) {
      var sum = 0;
      weights[node].forEach((other, length) {
        if (colours[other] == colour) {
          sum += length;
        }
      });
      return sum;
    }

    // Жадібний варіант — відправна точка для перебору.
    final greedy = List<int>.filled(count, -1);
    var bestCost = 0;
    for (final node in order) {
      var bestColour = 0;
      var bestConflict = conflict(greedy, node, 0);
      for (var colour = 1; colour < shadeCount; colour++) {
        final value = conflict(greedy, node, colour);
        if (value < bestConflict) {
          bestColour = colour;
          bestConflict = value;
        }
      }
      greedy[node] = bestColour;
      bestCost += bestConflict;
    }
    var best = greedy;
    final colours = List<int>.filled(count, -1);
    var steps = 0;
    const stepLimit = 500000;
    void search(int depth, int cost) {
      if (cost >= bestCost || steps >= stepLimit) {
        return;
      }
      steps++;
      if (depth == order.length) {
        bestCost = cost;
        best = List.of(colours);
        return;
      }
      final node = order[depth];
      // Перша область завжди має колір 0: інакше той самий варіант перебирався б тричі.
      final limit = depth == 0 ? 1 : shadeCount;
      for (var colour = 0; colour < limit; colour++) {
        colours[node] = colour;
        search(depth + 1, cost + conflict(colours, node, colour));
      }
      colours[node] = -1;
    }

    if (count > 0) {
      search(0, 0);
    }

    // Найбільша за площею група отримує основний колір, далі — темніший і світліший.
    final area = List<double>.filled(shadeCount, 0);
    final first = List<int>.filled(shadeCount, count);
    for (var node = 0; node < count; node++) {
      area[best[node]] += oblasts[node].extent;
      if (node < first[best[node]]) {
        first[best[node]] = node;
      }
    }
    final ranked = List<int>.generate(shadeCount, (i) => i)
      ..sort((a, b) {
        final byArea = area[b].compareTo(area[a]);
        return byArea != 0 ? byArea : first[a].compareTo(first[b]);
      });
    final shadeOfColour = {for (var shade = 0; shade < shadeCount; shade++) ranked[shade]: shade};
    return {
      for (var node = 0; node < count; node++) oblasts[node].oblastUid: shadeOfColour[best[node]]!,
    };
  }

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
