import 'package:material_ui/material_ui.dart';

import 'logo_shape.dart';

/// Знак «Відбій»: жовта мапа України й біла галочка — по всій країні відбій.
/// Та сама геометрія, що у значку застосунку (tools/logo/make_logo.py),
/// у полі 108 × 108.
class AppMark extends StatelessWidget {
  const AppMark({super.key, this.size = 32});

  final double size;

  static const background = Color(0xFF234A6E);
  static const check = Color(0xFFFFFFFF);
  static const map = Color(0xFFFFCB52);

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MarkPainter()),
    );
  }
}

class _MarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Видима частина значка — середина поля: квадрат 72 × 72 з відступом 18.
    final scale = size.width / 72;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-18, -18);

    final plate = RRect.fromRectAndRadius(
      const Rect.fromLTWH(18, 18, 72, 72),
      const Radius.circular(18),
    );
    canvas.drawRRect(plate, Paint()..color = AppMark.background);

    final ukraine = Path()..moveTo(logoUkraine[0], logoUkraine[1]);
    for (var i = 2; i + 1 < logoUkraine.length; i += 2) {
      ukraine.lineTo(logoUkraine[i], logoUkraine[i + 1]);
    }
    ukraine.close();
    canvas.drawPath(ukraine, Paint()..color = AppMark.map);
    canvas.drawPath(
      ukraine,
      Paint()
        ..color = AppMark.map
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );

    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Галочка з широкою облямівкою кольору тла: вона відділяє її від мапи.
    final check = Path()
      ..moveTo(43, 54.5)
      ..lineTo(51.5, 63)
      ..lineTo(68, 43);
    canvas.drawPath(check, stroke(AppMark.background, 13));
    canvas.drawPath(check, stroke(AppMark.check, 7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
