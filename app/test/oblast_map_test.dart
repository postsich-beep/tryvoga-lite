import 'package:chutky/api/models.dart';
import 'package:chutky/geo/oblast_geo.dart';
import 'package:chutky/ui/map_palette.dart';
import 'package:chutky/ui/oblast_map.dart';
import 'package:chutky/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  final geo = testOblastGeo();
  Hromada hromada(String title) => geo.hromadas.firstWhere((h) => h.title.startsWith(title));
  OblastRaion raion(String title) => geo.raions.firstWhere((r) => r.title.startsWith(title));
  List<AlertItem> items(List<Map<String, dynamic>> alerts) => [
    for (final alert in alerts) AlertItem.fromJson(alert),
  ];

  group('розклад тривог за громадами', () {
    test('без тривог усі громади спокійні', () {
      final alerts = OblastAlerts(geo, const []);

      expect(alerts.whole, AlertPaint.calm);
      expect(geo.hromadas.map(alerts.hromada).toSet(), {AlertPaint.calm});
      expect(alerts.offMap, isEmpty);
    });

    test('тривога в районі поширюється на всі його громади', () {
      final alerts = OblastAlerts(
        geo,
        items([alertJson(uid: '90', title: 'Львівський район', type: 'raion', level: 'yellow')]),
      );

      expect(alerts.hromada(hromada('Бібрська')), AlertPaint.yellow);
      expect(alerts.hromada(hromada('Городоцька')), AlertPaint.yellow);
      expect(alerts.hromada(hromada('Бориславська')), AlertPaint.calm);
      expect(alerts.raion(raion('Львівський')), AlertPaint.yellow);
      expect(alerts.raion(raion('Дрогобицький')), AlertPaint.calm);
    });

    test('тривога в громаді не зачіпає сусідів і район', () {
      final alerts = OblastAlerts(
        geo,
        items([alertJson(uid: '867', title: 'Бориславська громада', type: 'hromada')]),
      );

      expect(alerts.hromada(hromada('Бориславська')), AlertPaint.red);
      expect(alerts.hromada(hromada('Східницька')), AlertPaint.calm);
      expect(alerts.raion(raion('Дрогобицький')), AlertPaint.calm);
    });

    test('громада бере найвищий рівень: свій, району чи області', () {
      final alerts = OblastAlerts(
        geo,
        items([
          alertJson(uid: '90', title: 'Львівський район', type: 'raion', level: 'yellow'),
          alertJson(uid: '833', title: 'Бібрська громада', type: 'hromada'),
        ]),
      );

      expect(alerts.hromada(hromada('Бібрська')), AlertPaint.red);
      expect(alerts.hromada(hromada('Городоцька')), AlertPaint.yellow);
    });

    test('тривога на всю область зафарбовує й громаду без ідентифікатора', () {
      final alerts = OblastAlerts(
        geo,
        items([alertJson(uid: '27', title: 'Львівська область', type: 'oblast', level: 'yellow')]),
      );

      expect(alerts.whole, AlertPaint.yellow);
      expect(geo.hromadas.map(alerts.hromada).toSet(), {AlertPaint.yellow});
    });

    test('тривога без рівня показується червоним', () {
      final alerts = OblastAlerts(
        geo,
        items([alertJson(uid: '867', title: 'Бориславська громада', type: 'hromada', level: null)]),
      );

      expect(alerts.hromada(hromada('Бориславська')), AlertPaint.red);
    });

    test('тривога в локації, якої немає на карті, не губиться', () {
      final alerts = OblastAlerts(
        geo,
        items([
          alertJson(uid: '9001', title: 'Невідома громада', type: 'hromada'),
          alertJson(uid: null, title: 'Без ідентифікатора', type: 'hromada'),
        ]),
      );

      expect(alerts.offMap.map((a) => a.locationTitle), ['Невідома громада', 'Без ідентифікатора']);
      expect(geo.hromadas.map(alerts.hromada).toSet(), {AlertPaint.calm});
    });
  });

  test('область вписується в прямокутник і стоїть посередині', () {
    const size = Size(360, 200);
    final projection = OblastProjection.fit(geo, size, padding: 10);
    final topLeft = projection.point(LatLng(geo.north, geo.west));
    final bottomRight = projection.point(LatLng(geo.south, geo.east));

    // Тестова область вища за прямокутник: її висота займає все місце між полями.
    expect(topLeft.dy, closeTo(10, 0.01));
    expect(bottomRight.dy, closeTo(190, 0.01));
    expect(topLeft.dx, greaterThan(10));
    expect(topLeft.dx + bottomRight.dx, closeTo(360, 0.01));
    expect(
      OblastProjection.aspect(geo),
      closeTo((bottomRight.dx - topLeft.dx) / (bottomRight.dy - topLeft.dy), 0.001),
    );
  });

  testWidgets('карта невисока, з підписами районів і кольорами за рівнем', (tester) async {
    final alerts = OblastAlerts(
      geo,
      items([alertJson(uid: '90', title: 'Львівський район', type: 'raion', level: 'yellow')]),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 360, child: OblastMap(geo: geo, alerts: alerts)),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(OblastMap)).height, lessThanOrEqualTo(200));
    expect(find.text('Львівський'), findsOneWidget);
    expect(find.text('Дрогобицький'), findsOneWidget);

    final paint = tester.widget<CustomPaint>(
      find.descendant(of: find.byType(OblastMap), matching: find.byType(CustomPaint)),
    );
    final painter = paint.painter! as OblastPainter;
    // Темна тема: ті самі рівні, кольори темної палітри.
    expect(painter.fill(hromada('Бібрська')), MapPalette.dark.yellow);
    expect(painter.fill(hromada('Бориславська')), MapPalette.dark.calm);
  });
}
