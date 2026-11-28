import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api/client.dart';
import 'api/fast_api.dart';
import 'api/mirror.dart';
import 'api/net.dart';
import 'config.dart';
import 'location/locator.dart';
import 'state/settings_controller.dart';
import 'ui/app.dart';
import 'update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsController();
  await settings.load();
  // Одне з'єднання, що живе між опитуваннями, для сервера й дзеркала.
  final http = keepAliveClient();
  final server = AppConfig.apiBaseUrl.isEmpty
      ? null
      : ApiClient(
          baseUrl: AppConfig.apiBaseUrl,
          timeout: AppConfig.requestTimeout,
          httpClient: http,
        );
  // Дерево регіонів для дзеркала читається одразу, поки будується перший кадр.
  final tree = loadMirrorTree()..ignore();
  final api = server == null
      ? null
      : FastApi(
          server: server,
          mirror: AppConfig.mirrorBaseUrl.isEmpty
              ? null
              : MirrorApi(baseUrl: AppConfig.mirrorBaseUrl, tree: () => tree, httpClient: http),
          places: loadBundledPlaces,
          hedgeAfter: AppConfig.hedgeAfter,
        );
  // Сам себе оновлює лише застосунок для Android, встановлений не з магазину.
  final updates = selfUpdateEnabled && defaultTargetPlatform == TargetPlatform.android
      ? UpdateService(
          platform: const MethodChannelUpdatePlatform(),
          startDelay: const Duration(seconds: 3),
        )
      : null;
  runApp(
    ChutkyApp(settings: settings, api: api, updates: updates, locator: const DeviceLocator()),
  );
}
