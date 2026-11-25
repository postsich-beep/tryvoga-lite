import 'package:material_ui/material_ui.dart';

import 'logo_outline.dart';

/// Знак «Відбій»: карта України з позначкою.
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
  static Path _polyline(List<double> flat, {required bool close}) {
    final path = Path()..moveTo(flat[0], flat[1]);
    for (var i = 2; i < flat.length; i += 2) {
      path.lineTo(flat[i], flat[i + 1]);
    }
    if (close) {
      path.close();
    }
    return path;
  }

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

    // Знак трохи зменшено відносно центру, як у значку застосунку.
    canvas.translate(54, 54);
    canvas.scale(0.96);
    canvas.translate(-54, -54);

    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final outline = _polyline(ukraineOutline, close: true);
    canvas.drawPath(outline, Paint()..color = AppMark.map);
    // Обвідка кольору заливки заокруглює гострі кути контуру.
    canvas.drawPath(outline, stroke(AppMark.map, 1.5));

    // Під позначкою — ширша лінія кольору тла, щоб її було видно на карті.
    final mark = _polyline(checkPoints, close: false);
    canvas.drawPath(mark, stroke(AppMark.background, 13));
    canvas.drawPath(mark, stroke(AppMark.check, 7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
