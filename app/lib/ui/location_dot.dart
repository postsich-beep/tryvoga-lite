import 'package:material_ui/material_ui.dart';

/// Позначка «ви приблизно тут» на картах країни й області.
class MyLocationDot extends StatelessWidget {
  const MyLocationDot({super.key});

  /// Розмір позначки разом з обідком.
  static const size = 16.0;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ви приблизно тут',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF1A73E8),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 3)],
        ),
      ),
    );
  }
}
