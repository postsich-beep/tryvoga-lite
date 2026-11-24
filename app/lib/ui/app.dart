import 'package:material_ui/material_ui.dart';

import '../api/client.dart';
import '../config.dart';
import '../state/settings_controller.dart';
import 'region_screen.dart';
import 'texts.dart';
import 'theme.dart';

class ChutkyApp extends StatelessWidget {
  const ChutkyApp({super.key, required this.settings, required this.api});

  final SettingsController settings;

  /// null, якщо під час збірки не задано адресу сервера.
  final RegionApi? api;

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
              : RegionScreen(
                  api: api,
                  settings: settings,
                  regionUid: AppConfig.regionUid,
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
