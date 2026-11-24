import '../api/models.dart';

/// Де діє тривога відносно міста.
enum PlaceAlertScope {
  /// У громаді самого міста.
  hromada,

  /// У районі, до якого належить місто.
  raion,

  /// В усій області.
  oblast,
}

/// Що відомо про тривогу в місті з офіційного статусу області.
class PlaceStatus {
  const PlaceStatus({
    required this.alerts,
    required this.scope,
    required this.reliable,
    required this.regionHasAlerts,
  });

  /// Тривоги, що стосуються міста, з найширшою першою.
  final List<AlertItem> alerts;

  /// Найширша зона тривоги, що стосується міста, або null.
  final PlaceAlertScope? scope;

  /// Чи можна сказати «у місті тривоги немає». Можна, якщо громада міста відома
  /// або тривог немає в усій області. Інакше застосунок не вгадує.
  final bool reliable;

  /// В області є тривога, хай і не в цьому місті.
  final bool regionHasAlerts;

  bool get alert => alerts.isNotEmpty;

  /// Найвищий рівень серед тривог міста: red, yellow або null.
  String? get level {
    if (alerts.isEmpty) {
      return null;
    }
    return alerts.any((a) => a.alertLevel != 'yellow') ? 'red' : 'yellow';
  }

  /// Найраніший початок серед тривог міста.
  DateTime? get startedAt {
    DateTime? earliest;
    for (final alert in alerts) {
      final started = alert.startedAt;
      if (started != null && (earliest == null || started.isBefore(earliest))) {
        earliest = started;
      }
    }
    return earliest;
  }
}

/// Застосовує офіційний статус області до міста: громада, район, вся область.
///
/// Правило безпеки те саме, що на сервері: якщо громаду міста не встановлено,
/// а в області є тривога, застосунок не каже «тривоги немає».
PlaceStatus placeStatus(RegionStatus status, Place place) {
  final oblast = <AlertItem>[];
  final raion = <AlertItem>[];
  final hromada = <AlertItem>[];
  for (final alert in status.alerts) {
    switch (alert.locationType) {
      case 'oblast':
      case 'city':
        oblast.add(alert);
      case 'raion':
        if (place.raion != null && alert.locationTitle == place.raion) {
          raion.add(alert);
        }
      case 'hromada':
        if (place.hromadaUid != null && alert.locationUid == place.hromadaUid) {
          hromada.add(alert);
        }
    }
  }
  final PlaceAlertScope? scope;
  if (oblast.isNotEmpty || status.coverage == Coverage.active) {
    scope = PlaceAlertScope.oblast;
  } else if (raion.isNotEmpty) {
    scope = PlaceAlertScope.raion;
  } else if (hromada.isNotEmpty) {
    scope = PlaceAlertScope.hromada;
  } else {
    scope = null;
  }
  final alerts = [...oblast, ...raion, ...hromada];
  if (scope == PlaceAlertScope.oblast && alerts.isEmpty) {
    // Тривога в усіх районах області: охоплення «active» без тривоги на область.
    alerts.addAll(status.alerts);
  }
  return PlaceStatus(
    alerts: alerts,
    scope: scope,
    reliable: place.hromadaUid != null || status.coverage == Coverage.none,
    regionHasAlerts: status.coverage != Coverage.none,
  );
}
