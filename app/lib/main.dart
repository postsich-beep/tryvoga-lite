import 'package:material_ui/material_ui.dart';

import 'api/client.dart';
import 'config.dart';
import 'state/settings_controller.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsController();
  await settings.load();
  final api = AppConfig.apiBaseUrl.isEmpty
      ? null
      : ApiClient(baseUrl: AppConfig.apiBaseUrl, timeout: AppConfig.requestTimeout);
  runApp(ChutkyApp(settings: settings, api: api));
}
