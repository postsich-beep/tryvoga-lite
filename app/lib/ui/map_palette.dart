import 'package:material_ui/material_ui.dart';

/// Кольори карти: спокійний теплий фон, тонкі світлі межі без чорних контурів.
/// Рівні тривоги мають однакове значення в обох темах.
class MapPalette {
  const MapPalette({
    required this.background,
    required this.calm,
    required this.yellow,
    required this.red,
    required this.noData,
    required this.raionBorder,
    required this.oblastBorder,
    required this.label,
  });

  factory MapPalette.of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  static const light = MapPalette(
    background: Color(0xFFECEEF2),
    calm: Color(0xFFEFE6D8),
    yellow: Color(0xFFFFCB52),
    red: Color(0xFFE9756C),
    noData: Color(0xFFF7F7F9),
    raionBorder: Color(0xFFDCCFBA),
    oblastBorder: Color(0xFFC2B299),
    label: Color(0xFF6E6558),
  );

  static const dark = MapPalette(
    background: Color(0xFF14171B),
    calm: Color(0xFF2C3036),
    yellow: Color(0xFFD9A62B),
    red: Color(0xFFC0514A),
    noData: Color(0xFF1B1F24),
    raionBorder: Color(0xFF3B4048),
    oblastBorder: Color(0xFF596069),
    label: Color(0xFFB8BEC7),
  );

  /// Фон екрана під картою.
  final Color background;
  final Color calm;
  final Color yellow;
  final Color red;

  /// Статус невідомий: фігура лишається без кольору.
  final Color noData;
  final Color raionBorder;
  final Color oblastBorder;

  /// Колір підпису на спокійному фоні.
  final Color label;
}
