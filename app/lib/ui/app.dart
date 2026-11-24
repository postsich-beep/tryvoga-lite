import 'package:material_ui/material_ui.dart';

import '../api/client.dart';
import '../geo/geo_data.dart';
import '../location/locator.dart';
import '../state/settings_controller.dart';
import '../update/update_service.dart';
import 'map_screen.dart';
import 'texts.dart';
import 'theme.dart';

class ChutkyApp extends StatelessWidget {
  const ChutkyApp({
    super.key,
    required this.settings,
    required this.api,
    this.geo,
    this.updates,
    this.locator,
  });

  final SettingsController settings;

  /// null, якщо під час збірки не задано адресу сервера.
  final RegionApi? api;

  /// Межі регіонів для тестів. У застосунку вони завантажуються з ресурсів.
  final GeoData? geo;

  /// Самооновлення тестових збірок.
  final UpdateService? updates;

  /// Геолокація для кнопки «Де я».
  final Locator? locator;

  @override
  Widget build(BuildContext context) {
    final api = this.api;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        return MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: settings.themeMode,
          home: api == null
              ? const MissingServerScreen()
              : MapScreen(
                  api: api,
                  settings: settings,
                  geo: geo,
                  updates: updates,
                  locator: locator,
                ),
        );
      },
    );
  }
}

/// Показується, якщо застосунок зібрано без адреси сервера.
class MissingServerScreen extends StatelessWidget {
  const MissingServerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(appName)),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Адресу сервера не задано під час збірки. Статус тривоги невідомий.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
