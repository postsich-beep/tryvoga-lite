import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api/client.dart';
import 'config.dart';
import 'location/locator.dart';
import 'state/settings_controller.dart';
import 'ui/app.dart';
import 'update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsController();
  await settings.load();
  final api = AppConfig.apiBaseUrl.isEmpty
      ? null
      : ApiClient(baseUrl: AppConfig.apiBaseUrl, timeout: AppConfig.requestTimeout);
  // Сам себе оновлює лише застосунок для Android, встановлений не з магазину.
  final updates = selfUpdateEnabled && defaultTargetPlatform == TargetPlatform.android
      ? UpdateService(platform: const MethodChannelUpdatePlatform())
      : null;
  runApp(
    ChutkyApp(settings: settings, api: api, updates: updates, locator: const DeviceLocator()),
  );
}
