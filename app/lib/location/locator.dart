import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Чому не вдалося визначити місце.
enum LocateFailure {
  /// Користувач не дав дозволу цього разу.
  denied,

  /// Дозвіл заборонено назавжди: змінити можна лише в налаштуваннях телефона.
  deniedForever,

  /// Геолокацію на телефоні вимкнено.
  serviceOff,

  /// Телефон не встиг визначити місце.
  timeout,

  /// Інша помилка.
  unavailable,
}

/// Місце телефона або причина, з якої його немає.
class LocateResult {
  const LocateResult.found(LatLng this.point) : failure = null;

  const LocateResult.failed(LocateFailure this.failure) : point = null;

  final LatLng? point;
  final LocateFailure? failure;
}

/// Визначає місце телефона для кнопки «Де я».
///
/// Координати лишаються на телефоні: за ними застосунок сам знаходить область
/// на карті, а серверу, як і раніше, передає лише ідентифікатор області.
abstract interface class Locator {
  Future<LocateResult> locate();

  /// Відкриває налаштування телефона, де можна дати дозвіл або ввімкнути геолокацію.
  Future<void> openSettings(LocateFailure failure);
}

/// Геолокація телефона. Досить приблизного місця: потрібна область, а не адреса.
class DeviceLocator implements Locator {
  const DeviceLocator();

  /// Скільки чекати на місце.
  static const _timeout = Duration(seconds: 12);

  /// Наскільки свіжим має бути останнє відоме місце, щоб не шукати заново.
  static const _freshness = Duration(minutes: 10);

  @override
  Future<LocateResult> locate() async {
    Position? last;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocateResult.failed(LocateFailure.serviceOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        return const LocateResult.failed(LocateFailure.denied);
      }
      if (permission == LocationPermission.deniedForever) {
        return const LocateResult.failed(LocateFailure.deniedForever);
      }

      last = await Geolocator.getLastKnownPosition();
      if (last != null && DateTime.now().difference(last.timestamp).abs() < _freshness) {
        return LocateResult.found(LatLng(last.latitude, last.longitude));
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: _timeout,
        ),
      );
      return LocateResult.found(LatLng(position.latitude, position.longitude));
    } on TimeoutException {
      // Свіжого місця немає: для вибору області годиться й останнє відоме.
      if (last != null) {
        return LocateResult.found(LatLng(last.latitude, last.longitude));
      }
      return const LocateResult.failed(LocateFailure.timeout);
    } on LocationServiceDisabledException {
      return const LocateResult.failed(LocateFailure.serviceOff);
    } on Exception {
      return const LocateResult.failed(LocateFailure.unavailable);
    }
  }

  @override
  Future<void> openSettings(LocateFailure failure) async {
    if (failure == LocateFailure.serviceOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }
}
