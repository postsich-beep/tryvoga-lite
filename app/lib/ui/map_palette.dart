import 'package:material_ui/material_ui.dart';

/// Кольори карти: спокійний теплий фон, тонкі світлі межі без чорних контурів.
/// Рівні тривоги мають однакове значення в обох темах.
///
/// На карті країни кожен рівень має три відтінки: сусідні області фарбуються
/// різними, тож навіть суцільна червона смуга областей не зливається в одну пляму.
/// Відтінок нічого не означає, він лише відділяє одну область від іншої.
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
    required this.calmShades,
    required this.yellowShades,
    required this.redShades,
    required this.onRedShades,
    required this.shadedRaionBorder,
    required this.shadedOblastBorder,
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
    calmShades: [Color(0xFFEFE6D8), Color(0xFFE3D5BF), Color(0xFFF7F1E7)],
    yellowShades: [Color(0xFFFFCB52), Color(0xFFF0B22E), Color(0xFFFFDD8C)],
    redShades: [Color(0xFFE9756C), Color(0xFFD4554C), Color(0xFFF3A099)],
    onRedShades: [Colors.white, Colors.white, Color(0xFF5A1A14)],
    shadedRaionBorder: Color(0x4DFFFFFF),
    shadedOblastBorder: Color(0xE6FFFFFF),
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
    calmShades: [Color(0xFF2C3036), Color(0xFF24282D), Color(0xFF363B42)],
    yellowShades: [Color(0xFFD9A62B), Color(0xFFBF8E1C), Color(0xFFE6B94E)],
    redShades: [Color(0xFFC0514A), Color(0xFFA6403A), Color(0xFFD06A62)],
    onRedShades: [Colors.white, Colors.white, Colors.white],
    shadedRaionBorder: Color(0x40000000),
    shadedOblastBorder: Color(0xE614171B),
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

  /// Відтінки рівнів для карти країни: 0 — основний колір рівня, 1 — темніший,
  /// 2 — світліший. Номер відтінку області дає `GeoData.shadeOf`.
  final List<Color> calmShades;
  final List<Color> yellowShades;
  final List<Color> redShades;

  /// Колір підпису на кожному червоному відтінку: на світлому білий не читається.
  final List<Color> onRedShades;

  /// Межі районів на карті країни: ледь помітні, щоб не різати відтінки.
  final Color shadedRaionBorder;

  /// Межа між областями на карті країни: світла щілина (у темній темі — темна).
  final Color shadedOblastBorder;
}
