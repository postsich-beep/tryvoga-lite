import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Чи вміє ця збірка оновлюватися сама. Для збірки в магазини вимикається:
/// `--dart-define=SELF_UPDATE=false` (оновлення там доставляє магазин).
const selfUpdateEnabled = bool.fromEnvironment('SELF_UPDATE', defaultValue: true);

/// Де лежать тестові збірки: файли `version.json` і `chutky.apk`.
const defaultUpdateBaseUrl =
    'https://github.com/postsich-beep/tryvoga-lite/releases/download/test';

/// На якому кроці оновлення.
enum UpdateStage {
  /// Нової версії немає або перевірка не вдалася.
  none,

  /// Є нова версія, можна оновлювати.
  available,

  /// Файл завантажується.
  downloading,

  /// Android просить дозволити цьому застосунку встановлювати оновлення.
  permission,

  /// Файл готовий; Android 12+ поставить його без вікон, щойно застосунок згорнуто.
  ready,

  /// Встановлення почалося: на Android 12+ застосунок за мить закриється,
  /// на старіших — відкрито системне вікно.
  installing,

  /// Завантажити, перевірити чи встановити не вдалося.
  failed,
}

/// Те, що оновленню потрібно від Android. Тести підставляють власну реалізацію.
abstract interface class UpdatePlatform {
  /// Номер встановленої збірки.
  Future<int> versionCode();

  /// Тека для завантаженого файла.
  Future<String> updateDir();

  /// Номер збірки завантаженого файла, якщо це справді наш застосунок; інакше -1.
  Future<int> apkVersionCode();

  /// Встановлює зараз. Повертає `permission`, якщо спершу потрібен дозвіл.
  /// [sha256] з version.json: Android-частина звіряє файл і видаляє зіпсований.
  Future<String> install({int? code, String? sha256, String? notes});

  /// Чи стане оновлення без вікон (Android 12+, дозвіл є, пристрій не відмовляв).
  Future<bool> silent();

  /// Поставити оновлення без вікон, щойно застосунок згорнуто або вимкнено екран.
  Future<void> installOnLeave({int? code, String? sha256, String? notes});

  /// Чи відкрили застосунок натиском на повідомлення «Вийшла нова версія».
  /// Позначка знімається: вдруге поверне false.
  Future<bool> takeUpdateRequest();

  /// Повідомлення натиснули, коли застосунок уже був відкритий.
  void listenForRequests(void Function() onRequest);

  /// Події Android-частини: `found` — фон знайшов нову версію; `pending` — відкрито
  /// вікно Android; `failed:<причина>` — встановлення не вдалося.
  void listenForEvents(void Function(String event) onEvent);
}

class MethodChannelUpdatePlatform implements UpdatePlatform {
  const MethodChannelUpdatePlatform();

  static const _channel = MethodChannel('chutky/update');
  static void Function()? _onRequest;
  static void Function(String event)? _onEvent;

  @override
  Future<int> versionCode() async => await _channel.invokeMethod<int>('versionCode') ?? 0;

  @override
  Future<String> updateDir() async => await _channel.invokeMethod<String>('updateDir') ?? '';

  @override
  Future<int> apkVersionCode() async =>
      await _channel.invokeMethod<int>('apkVersionCode') ?? -1;

  @override
  Future<String> install({int? code, String? sha256, String? notes}) async =>
      await _channel.invokeMethod<String>('install', {
        'code': code,
        'sha256': sha256,
        'notes': notes,
      }) ??
      '';

  @override
  Future<bool> silent() async => await _channel.invokeMethod<bool>('silent') ?? false;

  @override
  Future<void> installOnLeave({int? code, String? sha256, String? notes}) =>
      _channel.invokeMethod<void>('installOnLeave', {
        'code': code,
        'sha256': sha256,
        'notes': notes,
      });

  @override
  Future<bool> takeUpdateRequest() async =>
      await _channel.invokeMethod<bool>('takeUpdateRequest') ?? false;

  @override
  void listenForRequests(void Function() onRequest) {
    _onRequest = onRequest;
    _listen();
  }

  @override
  void listenForEvents(void Function(String event) onEvent) {
    _onEvent = onEvent;
    _listen();
  }

  static void _listen() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'updateRequested':
          _onRequest?.call();
        case 'event':
          final event = call.arguments;
          if (event is String) {
            _onEvent?.call(event);
          }
      }
    });
  }
}

/// Самооновлення тестових збірок: знаходить нову версію, завантажує її
/// й ставить. На Android 12+ — без вікон і лише тоді, коли застосунок згорнуто
/// (або користувач сам натиснув «Перезапустити зараз»); на старіших Android
/// встановлення підтверджує користувач.
class UpdateService extends ChangeNotifier {
  UpdateService({
    required this.platform,
    http.Client? client,
    this.baseUrl = defaultUpdateBaseUrl,
    DateTime Function()? clock,
    this.startDelay = Duration.zero,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  /// Затримка першої перевірки після запуску: перші секунди мережа потрібна
  /// статусу тривог, а не файлу версії.
  final Duration startDelay;

  static const fileName = 'chutky.apk';

  /// Як часто перевіряти наявність нової версії без прохання користувача.
  static const checkInterval = Duration(minutes: 30);

  /// Скільки чекати наступної порції файла, перш ніж визнати завантаження обірваним.
  static const stallTimeout = Duration(seconds: 30);

  final UpdatePlatform platform;
  final String baseUrl;
  final http.Client _client;
  final DateTime Function() _clock;

  UpdateStage _stage = UpdateStage.none;
  int? _newCode;
  String? _newName;
  String? _newNotes;
  String? _newSha;
  int? _newSize;
  String? _failure;
  bool _silent = false;
  double? _progress;
  DateTime? _checkedAt;
  bool _busy = false;
  bool _started = false;
  bool _disposed = false;

  UpdateStage get stage => _stage;

  /// Номер нової збірки, якщо вона є.
  int? get newCode => _newCode;

  /// Назва нової версії, якщо її вказано.
  String? get newName => _newName;

  /// «Що нового» в новій збірці (app/whats_new.txt), якщо є.
  String? get newNotes => _newNotes;

  /// Розмір файла нової збірки в байтах, якщо його вказано.
  int? get newSize => _newSize;

  /// Чи встановлення йде без вікон Android (Android 12+).
  bool get silent => _silent;

  /// Чому встановлення не вдалося: `conflict`, `storage`, `blocked`, `incompatible`,
  /// `invalid`, `other`; null — не завантажилося.
  String? get failure => _failure;

  /// Частка завантаженого від 0 до 1 або null, якщо розмір файла невідомий.
  double? get progress => _progress;

  /// Пояснення невдачі людською мовою.
  String get failureText => switch (_failure) {
    'conflict' =>
      'Нова версія підписана іншим ключем, тож Android не ставить її поверх. '
          'Потрібно видалити «Відбій» і встановити його заново.',
    'storage' => 'Замало місця на телефоні. Звільніть близько 150 МБ і спробуйте ще раз.',
    'blocked' =>
      'Android заблокував встановлення. На Samsung перевірте, чи вимкнено '
          'Auto Blocker (Налаштування → Безпека), і спробуйте ще раз.',
    'incompatible' => 'Ця версія не підходить для вашого телефона.',
    'invalid' => 'Файл оновлення пошкоджено. Спробуйте ще раз — його буде завантажено заново.',
    'other' => 'Android не встановив оновлення. Спробуйте ще раз.',
    _ => 'Файл оновлення не завантажився. Перевірте інтернет і спробуйте ще раз.',
  };

  void _set(UpdateStage stage) {
    _stage = stage;
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Перша перевірка після запуску. Якщо застосунок відкрили з повідомлення
  /// «Вийшла нова версія», оновлення починається одразу, без зайвого натиску.
  Future<void> start() async {
    platform.listenForRequests(() => unawaited(_updateRequested()));
    platform.listenForEvents(_onEvent);
    var requested = false;
    try {
      requested = await platform.takeUpdateRequest();
    } on Exception {
      requested = false;
    }
    if (requested) {
      await _updateRequested();
    } else {
      if (startDelay > Duration.zero) {
        await Future<void>.delayed(startDelay);
      }
      await check();
    }
    _started = true;
  }

  /// Застосунок живе (наприклад, оновився статус карти): перевірити, якщо давно не
  /// перевіряли. Так знаходиться нова версія й на планшеті, що весь час відкритий.
  void tick() {
    if (_started) {
      unawaited(check());
    }
  }

  Future<void> _updateRequested() async {
    await check(force: true);
    if (_stage == UpdateStage.available) {
      await update();
    }
  }

  void _onEvent(String event) {
    if (event == 'found') {
      unawaited(check(force: true));
    } else if (event == 'pending') {
      // Android усе ж показав своє вікно підтвердження.
      _silent = false;
      _set(UpdateStage.installing);
    } else if (event.startsWith('failed:')) {
      final reason = event.substring('failed:'.length);
      if (reason == 'aborted' || reason == 'pending') {
        // Скасовано у вікні Android або чекає натиску на повідомлення: пропозиція лишається.
        if (_newCode != null) {
          _set(UpdateStage.available);
        }
        return;
      }
      _failure = reason;
      _set(UpdateStage.failed);
    }
  }

  /// Перевіряє, чи з'явилася нова версія. Помилки мовчки ігноруються:
  /// оновлення не має заважати основній роботі застосунку.
  Future<void> check({bool force = false}) async {
    if (_busy ||
        _stage == UpdateStage.downloading ||
        _stage == UpdateStage.ready ||
        _stage == UpdateStage.installing) {
      return;
    }
    final now = _clock();
    final checkedAt = _checkedAt;
    if (!force && checkedAt != null && now.difference(checkedAt) < checkInterval) {
      return;
    }
    _checkedAt = now;
    _busy = true;
    try {
      final current = await platform.versionCode();
      final response = await _client
          .get(Uri.parse('$baseUrl/version.json'))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        return;
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map<String, dynamic>) {
        return;
      }
      final code = data['code'];
      if (code is! int) {
        return;
      }
      if (code > current) {
        _newCode = code;
        _newName = data['name'] is String ? data['name'] as String : null;
        final notes = data['notes'];
        _newNotes = notes is String && notes.trim().isNotEmpty ? notes.trim() : null;
        final sha = data['sha256'];
        _newSha = sha is String && sha.length == 64 ? sha.toLowerCase() : null;
        final size = data['size'];
        _newSize = size is int && size > 0 ? size : null;
        _set(UpdateStage.available);
      } else if (_stage != UpdateStage.none) {
        _newCode = null;
        _newName = null;
        _newNotes = null;
        _newSha = null;
        _newSize = null;
        _set(UpdateStage.none);
      }
    } on Exception {
      // Немає зв'язку або сховище недоступне: спробуємо пізніше.
    } finally {
      _busy = false;
    }
  }

  /// Завантажує нову версію, якщо її ще немає на телефоні. Далі на Android 12+ —
  /// «готово, встановиться після згортання», на старіших — системне вікно.
  Future<void> update() async {
    final target = _newCode;
    if (_busy || target == null) {
      return;
    }
    _busy = true;
    _failure = null;
    try {
      final current = await platform.versionCode();
      // Файл старішої збірки, ніж нова (лишився від минулої спроби), не ставимо.
      if (await platform.apkVersionCode() < target) {
        _progress = 0;
        _set(UpdateStage.downloading);
        await _download();
        // Завантажене має бути нашим застосунком і новішим за встановлений.
        if (await platform.apkVersionCode() <= current) {
          throw const FormatException('завантажений файл не є новішою версією');
        }
      }
      _silent = await platform.silent();
      if (_silent) {
        await platform.installOnLeave(code: target, sha256: _newSha, notes: _newNotes);
        _set(UpdateStage.ready);
      } else {
        final result = await platform.install(code: target, sha256: _newSha, notes: _newNotes);
        _set(result == 'permission' ? UpdateStage.permission : UpdateStage.installing);
      }
    } on Exception {
      _set(UpdateStage.failed);
    } finally {
      _busy = false;
    }
  }

  /// «Перезапустити зараз»: поставити готове оновлення негайно (застосунок закриється).
  Future<void> restartNow() async {
    if (_busy || _stage != UpdateStage.ready) {
      return;
    }
    _busy = true;
    try {
      final result = await platform.install(code: _newCode, sha256: _newSha, notes: _newNotes);
      _set(result == 'permission' ? UpdateStage.permission : UpdateStage.installing);
    } on Exception {
      _set(UpdateStage.failed);
    } finally {
      _busy = false;
    }
  }

  /// Користувач повернувся в застосунок: якщо чекали на дозвіл — продовжуємо,
  /// інакше перевіряємо, чи немає нової версії.
  Future<void> onResumed() async {
    switch (_stage) {
      case UpdateStage.permission:
        await update();
      case UpdateStage.ready:
        // Оновлення поставиться під час наступного згортання.
        break;
      case UpdateStage.installing:
        // Встановлення скасовано або ще триває: знову показуємо пропозицію.
        _set(UpdateStage.available);
        await check();
      default:
        await check();
    }
  }

  Future<void> _download() async {
    final dir = await platform.updateDir();
    final target = File('$dir/$fileName');
    // Своє ім'я тимчасового файла: фонова перевірка (Android) пише в інший.
    final part = File('$dir/$fileName.ui.part');
    final response = await _client
        .send(http.Request('GET', Uri.parse('$baseUrl/$fileName')))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength ?? _newSize;
    var received = 0;
    var shown = 0.0;
    var complete = false;
    final sink = part.openWrite();
    try {
      // Зв'язок «завис» без помилки — не чекаємо вічно на тих самих відсотках.
      await for (final chunk in response.stream.timeout(stallTimeout)) {
        sink.add(chunk);
        received += chunk.length;
        if (total != null && total > 0) {
          final progress = received / total;
          if (progress - shown >= 0.02 || progress >= 1) {
            shown = progress;
            _progress = progress;
            _set(UpdateStage.downloading);
          }
        }
      }
      if (total != null && total > 0 && received != total) {
        throw HttpException('завантажено $received з $total байтів');
      }
      complete = true;
    } finally {
      await sink.close();
      if (!complete && part.existsSync()) {
        part.deleteSync();
      }
    }
    if (target.existsSync()) {
      target.deleteSync();
    }
    part.renameSync(target.path);
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }
}
