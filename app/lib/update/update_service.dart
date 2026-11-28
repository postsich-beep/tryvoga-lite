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

  /// Відкрито системне вікно встановлення.
  installing,

  /// Завантажити чи перевірити файл не вдалося.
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

  /// Відкриває встановлення. Повертає `permission`, якщо спершу потрібен дозвіл.
  Future<String> install();

  /// Чи відкрили застосунок натиском на повідомлення «Вийшла нова версія».
  /// Позначка знімається: вдруге поверне false.
  Future<bool> takeUpdateRequest();

  /// Повідомлення натиснули, коли застосунок уже був відкритий.
  void listenForRequests(void Function() onRequest);
}

class MethodChannelUpdatePlatform implements UpdatePlatform {
  const MethodChannelUpdatePlatform();

  static const _channel = MethodChannel('chutky/update');

  @override
  Future<int> versionCode() async => await _channel.invokeMethod<int>('versionCode') ?? 0;

  @override
  Future<String> updateDir() async => await _channel.invokeMethod<String>('updateDir') ?? '';

  @override
  Future<int> apkVersionCode() async =>
      await _channel.invokeMethod<int>('apkVersionCode') ?? -1;

  @override
  Future<String> install() async => await _channel.invokeMethod<String>('install') ?? '';

  @override
  Future<bool> takeUpdateRequest() async =>
      await _channel.invokeMethod<bool>('takeUpdateRequest') ?? false;

  @override
  void listenForRequests(void Function() onRequest) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'updateRequested') {
        onRequest();
      }
    });
  }
}

/// Самооновлення тестових збірок: знаходить нову версію, завантажує її
/// й відкриває системне встановлення. Підтвердити встановлення має користувач:
/// без цього Android оновлень не ставить.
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

  final UpdatePlatform platform;
  final String baseUrl;
  final http.Client _client;
  final DateTime Function() _clock;

  UpdateStage _stage = UpdateStage.none;
  int? _newCode;
  String? _newName;
  String? _newNotes;
  double? _progress;
  DateTime? _checkedAt;
  bool _busy = false;
  bool _disposed = false;

  UpdateStage get stage => _stage;

  /// Номер нової збірки, якщо вона є.
  int? get newCode => _newCode;

  /// Назва нової версії, якщо її вказано.
  String? get newName => _newName;

  /// «Що нового» в новій збірці (app/whats_new.txt), якщо є.
  String? get newNotes => _newNotes;

  /// Частка завантаженого від 0 до 1 або null, якщо розмір файла невідомий.
  double? get progress => _progress;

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
  }

  Future<void> _updateRequested() async {
    await check(force: true);
    if (_stage == UpdateStage.available) {
      await update();
    }
  }

  /// Перевіряє, чи з'явилася нова версія. Помилки мовчки ігноруються:
  /// оновлення не має заважати основній роботі застосунку.
  Future<void> check({bool force = false}) async {
    if (_busy || _stage == UpdateStage.downloading || _stage == UpdateStage.installing) {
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
        _set(UpdateStage.available);
      } else if (_stage != UpdateStage.none) {
        _newCode = null;
        _newName = null;
        _newNotes = null;
        _set(UpdateStage.none);
      }
    } on Exception {
      // Немає зв'язку або сховище недоступне: спробуємо пізніше.
    } finally {
      _busy = false;
    }
  }

  /// Завантажує нову версію, якщо її ще немає на телефоні, і відкриває встановлення.
  Future<void> update() async {
    if (_busy || _newCode == null) {
      return;
    }
    _busy = true;
    try {
      final current = await platform.versionCode();
      if (await platform.apkVersionCode() <= current) {
        _progress = 0;
        _set(UpdateStage.downloading);
        await _download();
        // Завантажене має бути нашим застосунком і новішим за встановлений.
        if (await platform.apkVersionCode() <= current) {
          throw const FormatException('завантажений файл не є новішою версією');
        }
      }
      final result = await platform.install();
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
    if (_stage == UpdateStage.permission) {
      await update();
    } else {
      if (_stage == UpdateStage.installing) {
        // Встановлення скасовано або ще триває: знову показуємо пропозицію.
        _set(UpdateStage.available);
      }
      await check();
    }
  }

  Future<void> _download() async {
    final dir = await platform.updateDir();
    final target = File('$dir/$fileName');
    final part = File('$dir/$fileName.part');
    final response = await _client
        .send(http.Request('GET', Uri.parse('$baseUrl/$fileName')))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength;
    var received = 0;
    var shown = 0.0;
    final sink = part.openWrite();
    try {
      await for (final chunk in response.stream) {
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
    } finally {
      await sink.close();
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
