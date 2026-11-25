import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Місто, за яким стежить користувач: своє, рідних, робота.
///
/// Ідентифікатори громади й району зберігаються разом із містом, щоб статус
/// на головному екрані рахувався з карти без завантаження бази міст.

class FavoritePlace {
  const FavoritePlace({
    required this.oblastUid,
    required this.placeId,
    required this.name,
    this.raionUid,
    this.hromadaUid,
  });

  factory FavoritePlace.fromJson(Map<String, dynamic> json) {
    return FavoritePlace(
      oblastUid: json['oblast'] as String,
      placeId: json['place'] as String,
      name: json['name'] as String,
      raionUid: json['raion'] as String?,
      hromadaUid: json['hromada'] as String?,
    );
  }

  final String oblastUid;
  final String placeId;
  final String name;
  final String? raionUid;
  final String? hromadaUid;

  Map<String, Object?> toJson() => {
    'oblast': oblastUid,
    'place': placeId,
    'name': name,
    'raion': raionUid,
    'hromada': hromadaUid,
  };

  bool same(String oblast, String place) => oblastUid == oblast && placeId == place;
}

/// Налаштування користувача, які зберігаються на телефоні.
class SettingsController extends ChangeNotifier {
  static const _themeKey = 'theme_mode';
  static const _favoritesKey = 'favorite_places';

  /// Більше міст на головному екрані не вміщається в один рядок прокрутки зручно.
  static const maxFavorites = 8;

  ThemeMode _themeMode = ThemeMode.system;
  List<FavoritePlace> _favorites = const [];

  /// Світла, темна або системна тема.
  ThemeMode get themeMode => _themeMode;

  /// «Мої міста» в порядку додавання.
  List<FavoritePlace> get favorites => _favorites;

  bool isFavorite(String oblastUid, String placeId) =>
      _favorites.any((f) => f.same(oblastUid, placeId));

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _themeMode = switch (prefs.getString(_themeKey)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _favorites = [
      for (final raw in prefs.getStringList(_favoritesKey) ?? const <String>[])
        ?_parse(raw),
    ];
    notifyListeners();
  }

  static FavoritePlace? _parse(String raw) {
    try {
      return FavoritePlace.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      // Пошкоджений запис не заважає решті міст.
      return null;
    }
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

  /// Додає місто до «Моїх міст» або прибирає його. false — місто не додано: їх уже максимум.
  Future<bool> toggleFavorite(FavoritePlace place) async {
    if (isFavorite(place.oblastUid, place.placeId)) {
      _favorites = [
        for (final f in _favorites)
          if (!f.same(place.oblastUid, place.placeId)) f,
      ];
    } else {
      if (_favorites.length >= maxFavorites) {
        return false;
      }
      _favorites = [..._favorites, place];
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _favoritesKey,
      [for (final f in _favorites) jsonEncode(f.toJson())],
    );
    return true;
  }
}
