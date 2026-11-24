import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Налаштування користувача, які зберігаються на телефоні.
class SettingsController extends ChangeNotifier {
  static const _themeKey = 'theme_mode';
  static const _unofficialKey = 'show_unofficial_channels';

  ThemeMode _themeMode = ThemeMode.system;
  bool _showUnofficial = false;

  /// Світла, темна або системна тема.
  ThemeMode get themeMode => _themeMode;

  /// Чи показувати неофіційні канали. За замовчуванням вимкнено.
  bool get showUnofficialChannels => _showUnofficial;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _themeMode = switch (prefs.getString(_themeKey)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _showUnofficial = prefs.getBool(_unofficialKey) ?? false;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) {
      return;
    }
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
  }

  Future<void> setShowUnofficialChannels(bool value) async {
    if (value == _showUnofficial) {
      return;
    }
    _showUnofficial = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_unofficialKey, value);
  }
}
