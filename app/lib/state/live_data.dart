import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../config.dart';

/// Дані із сервера, які оновлюються, поки екран відкрито.
///
/// Правило те саме, що на сервері: дані, які давно не підтверджувалися,
/// спершу позначаються застарілими, а згодом не показуються взагалі.
class LiveData<T> extends ChangeNotifier {
  LiveData({
    required this.fetch,
    required this.markedStale,
    DateTime Function()? clock,
    this.pollInterval = AppConfig.pollInterval,
    this.retryInterval = AppConfig.retryInterval,
    this.staleAfter = AppConfig.staleAfter,
    this.maxAge = AppConfig.maxAge,
  }) : _clock = clock ?? DateTime.now;

  final Future<T> Function() fetch;

  /// Чи позначив сервер ці дані застарілими.
  final bool Function(T value) markedStale;
  final Duration pollInterval;
  final Duration retryInterval;
  final Duration staleAfter;
  final Duration maxAge;
  final DateTime Function() _clock;

  T? _value;
  DateTime? _receivedAt;
  ApiException? _error;
  bool _refreshing = false;
  bool _active = false;
  bool _disposed = false;
  Timer? _timer;

  /// Останні отримані дані або null, якщо їх немає чи вони надто старі.
  T? get value => _age == null || _age! > maxAge ? null : _value;

  DateTime? get receivedAt => _receivedAt;

  /// Помилка останньої спроби або null, якщо вона була успішною.
  ApiException? get error => _error;

  /// Дані показуються, але могли змінитися: давно не було підтвердження.
  bool get isStale {
    final shown = value;
    if (shown == null) {
      return false;
    }
    return markedStale(shown) || _error != null || _age! > staleAfter;
  }

  /// Чи можна показувати «тривог немає». Застарілі дані (позначені сервером
  /// чи старші за [staleAfter], наприклад після повернення з фону) показують лише
  /// тривоги, а спокій — як «невідомо»: застарілий «відбій» небезпечніший за помилку.
  /// Одна невдала спроба оновлення спокою не скасовує, лише вік і позначка сервера.
  bool get calmTrusted {
    final shown = value;
    if (shown == null) {
      return false;
    }
    return !markedStale(shown) && _age! <= staleAfter;
  }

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

  /// Зупиняє оновлення, коли екран не видно.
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
    try {
      _value = await fetch();
      _receivedAt = _clock();
      _error = null;
    } on ApiException catch (error) {
      _error = error;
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

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
