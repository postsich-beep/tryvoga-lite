import 'package:material_ui/material_ui.dart';

/// Знак «Чутки»: вухо, що прислухається. Та сама геометрія, що у значку
/// застосунку (tools/logo/make_logo.py), у полі 108 × 108.
class ChutkyMark extends StatelessWidget {
  const ChutkyMark({super.key, this.size = 32});

  final double size;

  static const background = Color(0xFF234A6E);
  static const ear = Color(0xFFFFFFFF);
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
    canvas.drawRRect(plate, Paint()..color = ChutkyMark.background);

    // Знак трохи зменшено й поставлено по центру, як у значку застосунку.
    canvas.translate(54, 54);
    canvas.scale(0.86);
    canvas.translate(-55, -54.5);

    Paint stroke(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final outer = Path()
      ..moveTo(46, 50)
      ..cubicTo(46, 35, 55, 27, 65, 27)
      ..cubicTo(76, 27, 83, 36, 83, 47)
      ..cubicTo(83, 59, 73, 62, 71, 72)
      ..cubicTo(69.5, 79.5, 64, 84, 57.5, 82.5)
      ..cubicTo(53, 81.4, 50.5, 78, 50, 74);
    final inner = Path()
      ..moveTo(55.5, 51)
      ..cubicTo(55.5, 43.5, 60, 39, 65.5, 39)
      ..cubicTo(70.5, 39, 73.5, 43, 73.5, 47.5);
    final near = Path()
      ..moveTo(36, 42)
      ..arcToPoint(const Offset(36, 62), radius: const Radius.circular(14), clockwise: false);
    final far = Path()
      ..moveTo(27, 34)
      ..arcToPoint(const Offset(27, 70), radius: const Radius.circular(25), clockwise: false);

    canvas.drawPath(outer, stroke(ChutkyMark.ear));
    canvas.drawPath(inner, stroke(ChutkyMark.ear));
    canvas.drawPath(near, stroke(ChutkyMark.wave));
    canvas.drawPath(far, stroke(ChutkyMark.wave));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
