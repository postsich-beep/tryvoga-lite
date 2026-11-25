import 'dart:convert';
import 'dart:io';

import 'package:chutky/geo/geo_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'support.dart';

void main() {
  group('умовна карта', () {
    final geo = testGeo();

    test('сусідні області мають різні відтінки, більша — основний', () {
      expect(geo.oblastBorders['27'], {'14': 2});
      expect(geo.shadeOf('27'), 0);
      expect(geo.shadeOf('14'), isNot(0));
      expect(geo.shadeOf('99'), 0);
    });

    test('точка потрапляє у свою область', () {
      expect(geo.oblastAt(const LatLng(49.5, 24)), '27');
      expect(geo.oblastAt(const LatLng(49.5, 28)), '27');
      expect(geo.oblastAt(const LatLng(49.5, 31)), '14');
    });

    test('точка поза картою не належить жодній області', () {
      expect(geo.oblastAt(const LatLng(40, 10)), isNull);
      expect(geo.oblastAt(const LatLng(52, 24)), isNull);
    });

    test('короткі назви для підписів', () {
      expect(geo.oblasts.first.shortTitle, 'Львівська');
      expect(geo.raions.first.shortTitle, 'Львівський');
    });
  });

  test('зіпсований файл карти — помилка', () {
    expect(() => GeoData.fromJson(null), throwsFormatException);
    expect(() => GeoData.fromJson(<String, dynamic>{}), throwsFormatException);
    expect(
      () => GeoData.fromJson({
        'bounds': [22.0, 48.0, 32.0, 51.0],
        'oblasts': [
          {'uid': '27', 'oblast': '27', 'title': 'Львівська область', 'label': [24, 49], 'rings': [
            [22, 48, 26],
          ]},
        ],
        'raions': <Object>[],
      }),
      throwsFormatException,
    );
  });

  group('справжня карта з ресурсів застосунку', () {
    final geo = GeoData.fromJson(
      jsonDecode(File(GeoData.assetPath).readAsStringSync()),
    );

    test('містить усі області й райони Львівщини', () {
      final oblastUids = {for (final oblast in geo.oblasts) oblast.uid};

      expect(oblastUids, containsAll(['27', '31', '14', '22', '28', '29', '30']));
      expect(geo.oblasts, hasLength(27));
      expect(geo.raions.where((raion) => raion.oblastUid == '27'), hasLength(7));
      expect(geo.attribution, contains('OpenStreetMap'));
    });

    test('сусіди з довгою спільною межею мають різні відтінки', () {
      final shades = geo.oblastShades;
      expect(shades.keys.toSet(), {for (final oblast in geo.oblasts) oblast.oblastUid});
      expect(shades.values.toSet(), {0, 1, 2});
      geo.oblastBorders.forEach((uid, neighbours) {
        neighbours.forEach((other, length) {
          if (length >= 25) {
            expect(shades[uid], isNot(shades[other]), reason: 'межа $uid і $other');
          }
        });
      });
      // Схід, де тривоги найчастіше: Харківщина, Донеччина, Луганщина,
      // Дніпропетровщина, Запоріжжя.
      for (final (a, b) in [
        ('22', '28'),
        ('28', '16'),
        ('22', '16'),
        ('9', '28'),
        ('9', '12'),
        ('12', '28'),
        ('9', '22'),
      ]) {
        expect(geo.oblastBorders[a], contains(b));
        expect(shades[a], isNot(shades[b]), reason: 'межа $a і $b');
      }
    });

    test('Київ усередині Київської області має інший відтінок', () {
      expect(geo.oblastBorders['31'], contains('14'));
      expect(geo.shadeOf('31'), isNot(geo.shadeOf('14')));
    });

    test('міста потрапляють у свої області', () {
      // Львів, Київ, Вишгород (Київська область), Харків, Одеса, Сімферополь.
      expect(geo.oblastAt(const LatLng(49.8397, 24.0297)), '27');
      expect(geo.oblastAt(const LatLng(50.4501, 30.5234)), '31');
      expect(geo.oblastAt(const LatLng(50.5840, 30.4890)), '14');
      expect(geo.oblastAt(const LatLng(49.9935, 36.2304)), '22');
      expect(geo.oblastAt(const LatLng(46.4825, 30.7233)), '18');
      expect(geo.oblastAt(const LatLng(44.9521, 34.1024)), '29');
    });

    test('Львів лежить у Львівському районі з ідентифікатором джерела', () {
      final raion = geo.raions.firstWhere(
        (shape) => shape.contains(const LatLng(49.8397, 24.0297)),
      );

      expect(raion.title, 'Львівський район');
      expect(raion.uid, '90');
      expect(raion.oblastUid, '27');
    });

    test('точка в морі чи за кордоном не належить жодній області', () {
      expect(geo.oblastAt(const LatLng(43.5, 31.5)), isNull);
      expect(geo.oblastAt(const LatLng(52.2297, 21.0122)), isNull);
    });
  });
}
