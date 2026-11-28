import 'package:material_ui/material_ui.dart';

import '../api/models.dart';

const _seed = Color(0xFF2F5D8A);

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  return ThemeData(
    colorScheme: scheme,
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}

/// Кольори картки статусу.
class AlertPalette {
  const AlertPalette({required this.background, required this.foreground});

  final Color background;
  final Color foreground;
}

/// Колір за рівнем тривоги: червоний, жовтий або спокійний.
/// Тривога без зазначеного рівня показується червоним.
AlertPalette alertPalette(BuildContext context, {required bool alert, String? level}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  if (!alert) {
    return AlertPalette(
      background: scheme.surfaceContainerHigh,
      foreground: scheme.onSurface,
    );
  }
  if (level == 'yellow') {
    return dark
        ? const AlertPalette(background: Color(0xFF574200), foreground: Color(0xFFFFE08A))
        : const AlertPalette(background: Color(0xFFFFE08A), foreground: Color(0xFF3A2C00));
  }
  return AlertPalette(
    background: scheme.errorContainer,
    foreground: scheme.onErrorContainer,
  );
}

AlertPalette statusPalette(BuildContext context, RegionStatus status) {
  return alertPalette(
    context,
    alert: status.coverage != Coverage.none,
    level: status.alertLevel,
  );
}

/// Статус невідомий (дані застаріли): не тривога, але й не «спокійно».
AlertPalette unknownPalette(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return AlertPalette(background: scheme.surfaceContainerHighest, foreground: scheme.onSurfaceVariant);
}
