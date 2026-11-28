import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../api/models.dart';
import '../config.dart';

/// Тримає статус регіону й оновлює його, поки застосунок відкрито.
///
/// Правило те саме, що на сервері: дані, які давно не підтверджувалися,
/// спершу позначаються застарілими, а згодом не показуються взагалі.
class RegionController extends ChangeNotifier {
  RegionController({
    required this.api,
    required this.regionUid,
    DateTime Function()? clock,
    this.pollInterval = AppConfig.pollInterval,
    this.retryInterval = AppConfig.retryInterval,
    this.staleAfter = AppConfig.staleAfter,
    this.maxAge = AppConfig.maxAge,
  }) : _clock = clock ?? DateTime.now;

  final RegionApi api;
  final String regionUid;
  final Duration pollInterval;
  final Duration retryInterval;
  final Duration staleAfter;
  final Duration maxAge;
  final DateTime Function() _clock;

  RegionStatus? _status;
  DateTime? _receivedAt;
  ApiException? _error;
  List<Channel> _channels = const [];
  bool _channelsLoaded = false;
  RegionPlaces? _places;
  bool _placesLoaded = false;
  int _placesFailures = 0;

  /// Скільки разів поспіль сервер може відмовити в базі міст, перш ніж застосунок
  /// вирішить, що бази там немає (старий сервер). Одна відмова буває й під час
  /// холодного старту сервера.
  static const placesAttempts = 3;
  bool _refreshing = false;
  bool _active = false;
  bool _disposed = false;
  Timer? _timer;

  /// Останній отриманий статус або null, якщо його немає чи він надто старий.
  RegionStatus? get status => _age == null || _age! > maxAge ? null : _status;

  /// Коли застосунок востаннє отримав статус від сервера.
  DateTime? get receivedAt => _receivedAt;

  /// Помилка останньої спроби або null, якщо вона була успішною.
  ApiException? get error => _error;

  /// Статус показується, але міг змінитися: давно не було підтвердження.
  bool get isStale {
    final shown = status;
    if (shown == null) {
      return false;
    }
    return shown.source.stale || _error != null || _age! > staleAfter;
  }

  /// Чи можна показувати «тривог немає»: те саме правило, що в LiveData.calmTrusted.
  bool get calmTrusted {
    final shown = status;
    if (shown == null) {
      return false;
    }
    return !shown.source.stale && _age! <= staleAfter;
  }

  /// Канали регіону: з бази місць, а якщо сервер її не має — зі старого переліку.
  List<Channel> get channels => _places?.regionChannels ?? _channels;

  /// База міст області або null, якщо сервер її ще не віддав.
  RegionPlaces? get places => _places;

  Duration? get _age {
    final receivedAt = _receivedAt;
    return receivedAt == null ? null : _clock().difference(receivedAt);
  }

  /// Починає оновлення: одразу і далі за розкладом.
  void start() {
    if (_active || _disposed) {
      return;
    }
    _active = true;
    unawaited(refresh());
  }

  /// Зупиняє оновлення, коли застосунок згорнуто.
  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Один запит до сервера. Після помилки попередні дані лишаються.
  Future<void> refresh() async {
    if (_refreshing || _disposed) {
      return;
    }
    _refreshing = true;
    _timer?.cancel();
    // Чи буде після статусу ще довантаження: тоді статус показується окремо, одразу.
    final more = !_placesLoaded || (_places == null && !_channelsLoaded);
    // Міста й канали (вони вбудовані в застосунок) вантажаться паралельно зі статусом:
    // новини області не чекають на мережу.
    final places = _placesLoaded
        ? null
        : _loadPlaces().then((_) {
            if (!_disposed && _places != null) {
              notifyListeners();
            }
          });
    try {
      final fresh = await api.fetchRegion(regionUid);
      _status = fresh;
      _receivedAt = _clock();
      _error = null;
    } on ApiException catch (error) {
      _error = error;
    }
    if (_disposed) {
      return;
    }
    // Статус показується одразу, не чекаючи переліку міст і каналів.
    if (more) {
      notifyListeners();
    }
    if (places != null) {
      await places;
    }
    if (_places == null && !_channelsLoaded) {
      await _loadChannels();
    }
    _refreshing = false;
    if (_disposed) {
      return;
    }
    notifyListeners();
    if (_active) {
      _timer = Timer(_error == null ? pollInterval : retryInterval, refresh);
    }
  }

  Future<void> _loadChannels() async {
    try {
      _channels = await api.fetchChannels(regionUid);
      _channelsLoaded = true;
    } on ApiException {
      // Перелік каналів не залежить від статусу: спробуємо наступного разу.
    }
  }

  Future<void> _loadPlaces() async {
    try {
      _places = await api.fetchPlaces(regionUid);
      _placesLoaded = true;
    } on ApiException catch (error) {
      // Без зв'язку спробуємо наступного разу. Відмова сервера може бути тимчасовою
      // (холодний старт): пробуємо ще, а після кількох поспіль вважаємо, що бази
      // міст на сервері немає, і лишаємо перелік каналів регіону.
      if (error.kind != ApiErrorKind.offline && ++_placesFailures >= placesAttempts) {
        _placesLoaded = true;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
