/// Налаштування збірки застосунку.
abstract final class AppConfig {
  /// Адреса сервера «Відбій». Значення за замовчуванням записане тут;
  /// для окремої збірки його можна замінити:
  /// `--dart-define=API_BASE_URL=https://...`.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: defaultApiBaseUrl,
  );

  /// Сервер на Render, розгорнутий 24 листопада 2026 року: docs/hosting.md.
  static const String defaultApiBaseUrl = 'https://chutky.onrender.com';

  /// Відкрите дзеркало API «Повітряна тривога»: з нього застосунок бере статус сам,
  /// поки сервер прокидається. Порожнє значення вимикає запасний шлях:
  /// `--dart-define=MIRROR_BASE_URL=`.
  static const String mirrorBaseUrl = String.fromEnvironment(
    'MIRROR_BASE_URL',
    defaultValue: 'https://siren.pp.ua/api/v3',
  );

  /// Скільки чекати на сервер, перш ніж паралельно спитати дзеркало.
  static const Duration hedgeAfter = Duration(milliseconds: 1200);

  /// Як часто застосунок запитує статус, поки його відкрито.
  static const Duration pollInterval = Duration(seconds: 15);

  /// Пауза перед повторною спробою після помилки.
  static const Duration retryInterval = Duration(seconds: 5);

  static const Duration requestTimeout = Duration(seconds: 10);

  /// Після цього часу без відповіді сервера дані позначаються застарілими.
  static const Duration staleAfter = Duration(seconds: 45);

  /// Після цього часу без відповіді сервера статус більше не показується:
  /// застарілий «відбій» небезпечніший за повідомлення про помилку.
  static const Duration maxAge = Duration(minutes: 10);
}
