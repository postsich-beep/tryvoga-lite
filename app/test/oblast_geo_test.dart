import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:chutky/geo/oblast_geo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'support.dart';

void main() {
  test('розбирає карту області: райони, громади та їхній зв\'язок', () {
    final geo = testOblastGeo();

    expect(geo.oblastUid, '27');
    expect([geo.west, geo.south, geo.east, geo.north], [22.0, 48.0, 26.0, 50.0]);
    expect(geo.raions.map((r) => r.shortTitle), ['Львівський', 'Дрогобицький']);
    expect(geo.raions.first.label.latitude, 49.0);
    expect(geo.raions.first.label.longitude, 23.0);
    expect(geo.hromadas, hasLength(4));
    expect(geo.hromadas.first.uid, '833');
    expect(geo.hromadas.first.raionUid, '90');
    expect(geo.hromadas.first.rings.single, hasLength(5));
    // Громада, якої джерело тривог не знає, лишається на карті без ідентифікатора.
    expect(geo.hromadas.last.uid, isNull);
    expect(geo.hromadas.last.raionUid, '91');
  });

  test('знаходить громаду за точкою', () {
    final geo = testOblastGeo();

    expect(geo.hromadaAt(const LatLng(48.5, 23))?.title, 'Бібрська міська громада');
    expect(geo.hromadaAt(const LatLng(49.5, 25))?.title, 'Східницька селищна громада');
    // Точка поза областю.
    expect(geo.hromadaAt(const LatLng(49, 31)), isNull);
  });

  test('точка у внутрішньому контурі належить громаді всередині, а не довколишній', () {
    final json = oblastGeoJson();
    json['hromadas'] = [
      {
        'uid': '1',
        'raion': 0,
        'title': 'Довколишня громада',
        'rings': [
          [22.0, 48.0, 26.0, 48.0, 26.0, 50.0, 22.0, 50.0, 22.0, 48.0],
          [23.0, 48.5, 25.0, 48.5, 25.0, 49.5, 23.0, 49.5, 23.0, 48.5],
        ],
        'holes': [1],
      },
      {
        'uid': '2',
        'raion': 0,
        'title': 'Місто всередині',
        'rings': [
          [23.0, 48.5, 25.0, 48.5, 25.0, 49.5, 23.0, 49.5, 23.0, 48.5],
        ],
      },
    ];
    final geo = OblastGeo.fromJson(json);

    expect(geo.hromadaAt(const LatLng(49, 24))?.title, 'Місто всередині');
    expect(geo.hromadaAt(const LatLng(48.2, 22.5))?.title, 'Довколишня громада');

    // Для карти країни довколишня громада — одна частина з вирізом.
    final around = geo.hromadaByUid('1')!;
    expect(around.parts, hasLength(1));
    expect(around.parts.single.outer, hasLength(5));
    expect(around.parts.single.holes, hasLength(1));
    expect(geo.hromadaByUid('2')!.parts.single.holes, isEmpty);
    expect(geo.hromadaByUid('немає'), isNull);
  });

  test('номер внутрішнього контуру має вказувати на контур після першого', () {
    for (final wrong in [0, 1, -1, 'текст']) {
      final json = oblastGeoJson();
      ((json['hromadas'] as List).first as Map<String, dynamic>)['holes'] = [wrong];

      expect(() => OblastGeo.fromJson(json), throwsFormatException, reason: '$wrong');
    }
  });

  test('неочікуваний формат — помилка, а не порожня карта', () {
    expect(() => OblastGeo.fromJson('текст'), throwsFormatException);
    expect(
      () => OblastGeo.fromJson(oblastGeoJson()..['bounds'] = [22.0, 48.0]),
      throwsFormatException,
    );
    expect(
      () => OblastGeo.fromJson(oblastGeoJson()..remove('oblast')),
      throwsFormatException,
    );

    final wrongRaion = oblastGeoJson();
    ((wrongRaion['hromadas'] as List).first as Map<String, dynamic>)['raion'] = 7;
    expect(() => OblastGeo.fromJson(wrongRaion), throwsFormatException);

    final brokenRing = oblastGeoJson();
    ((brokenRing['hromadas'] as List).first as Map<String, dynamic>)['rings'] = [
      [22.0, 48.0, 24.0],
    ];
    expect(() => OblastGeo.fromJson(brokenRing), throwsFormatException);
  });

  group('файли карт у ресурсах застосунку', () {
    final files = Directory('assets/geo/hromadas')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    OblastGeo read(File file) => OblastGeo.fromJson(jsonDecode(file.readAsStringSync()));

    test('є карта кожної області з районами', () {
      final uids = {for (final file in files) file.uri.pathSegments.last.split('.').first};

      // 24 області. Київ, Севастополь і Крим малюються однією фігурою: карт громад немає.
      expect(uids, hasLength(24));
      expect(uids.intersection({'29', '30', '31'}), isEmpty);
      for (final file in files) {
        expect(file.path, endsWith('/${read(file).oblastUid}.json'));
      }
    });

    test('усі громади України на місці, ідентифікатори не повторюються', () {
      final uids = <String>[];
      var total = 0;
      var unknown = 0;
      var withHoles = 0;
      for (final file in files) {
        final geo = read(file);
        expect(geo.raions, isNotEmpty);
        for (final hromada in geo.hromadas) {
          total++;
          expect(hromada.rings, isNotEmpty, reason: hromada.title);
          if (hromada.holes.isNotEmpty) {
            withHoles++;
            // Кожен контур належить рівно одній частині: або зовнішній, або виріз.
            final counted = hromada.parts.fold(0, (sum, part) => sum + 1 + part.holes.length);
            expect(counted, hromada.rings.length, reason: hromada.title);
          }
          final uid = hromada.uid;
          if (uid == null) {
            unknown++;
          } else {
            uids.add(uid);
          }
        }
      }

      expect(total, 1469);
      expect(withHoles, 74);
      expect(uids.toSet(), hasLength(uids.length));
      // Без пари в джерелі тривог: 11 громад у районах Луганщини, яких джерело
      // не має, і дві однойменні громади Сумського району.
      expect(unknown, 13);
    });

    test('точки підписів і контури лежать у межах області', () {
      for (final file in files) {
        final geo = read(file);
        for (final raion in geo.raions) {
          expect(raion.label.longitude, inInclusiveRange(geo.west, geo.east), reason: raion.title);
          expect(raion.label.latitude, inInclusiveRange(geo.south, geo.north), reason: raion.title);
        }
        final points = [
          for (final hromada in geo.hromadas) ...hromada.rings.expand((ring) => ring),
        ];
        final longitudes = points.map((point) => point.longitude);
        final latitudes = points.map((point) => point.latitude);
        // Межі області — це саме крайні точки її громад.
        expect(longitudes.reduce(math.min), geo.west, reason: file.path);
        expect(longitudes.reduce(math.max), geo.east, reason: file.path);
        expect(latitudes.reduce(math.min), geo.south, reason: file.path);
        expect(latitudes.reduce(math.max), geo.north, reason: file.path);
      }
    });

    test('місто Харків має ідентифікатор, під яким джерело веде його окремо', () {
      final kharkiv = read(File(OblastGeo.assetPath('22')));
      final city = kharkiv.hromadas.singleWhere((h) => h.title == 'Харківська міська громада');

      expect(city.uid, '1293');
    });
  });
}
