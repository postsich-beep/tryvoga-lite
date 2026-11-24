import 'package:material_ui/material_ui.dart';

/// Знак «Відбій»: хвиля сигналу затихає, і її наступний змах — уже позначка.
/// Та сама геометрія, що у значку застосунку (tools/logo/make_logo.py),
/// у полі 108 × 108.
class AppMark extends StatelessWidget {
  const AppMark({super.key, this.size = 32});

  final double size;

  static const background = Color(0xFF234A6E);
  static const check = Color(0xFFFFFFFF);
  static const wave = Color(0xFFFFCB52);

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

    // Знак трохи зменшено й поставлено по центру, як у значку застосунку.
    canvas.translate(54, 54);
    canvas.scale(0.86);
    canvas.translate(-53.75, -53.7);

    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Дві півхвилі, що слабшають.
    final wave = Path()
      ..moveTo(27, 57)
      ..cubicTo(32.04, 33.88, 35.96, 33.88, 41, 57)
      ..cubicTo(45.14, 71.28, 48.36, 71.28, 52.5, 57);
    // Позначка починається там, де закінчується хвиля.
    final check = Path()
      ..moveTo(52.5, 57)
      ..lineTo(61, 65.5)
      ..lineTo(80.5, 43);

    canvas.drawPath(wave, stroke(AppMark.wave, 6.5));
    canvas.drawPath(check, stroke(AppMark.check, 7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
