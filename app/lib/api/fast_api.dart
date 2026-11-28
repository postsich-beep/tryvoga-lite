import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'client.dart';
import 'mirror.dart';
import 'models.dart';

/// Звідки застосунок бере дані, щоб не чекати на сервер, який прокидається.
///
/// Спершу питає власний сервер. Якщо той не відповів за [hedgeAfter] або відповів
/// помилкою, паралельно питає запасне джерело й показує те, що прийде першим:
/// - статус тривог — напряму з дзеркала siren.pp.ua (те саме джерело, що в сервера);
/// - міста й канали області — з бази, вбудованої в застосунок (та сама, що на сервері).
///
/// Запит до сервера не скасовується: він будить сервер, і наступне оновлення
/// вже прийде від нього.
class FastApi implements RegionApi {
  FastApi({
    required this.server,
    this.mirror,
    this.places,
    this.hedgeAfter = const Duration(milliseconds: 1200),
    this.placesHedgeAfter = Duration.zero,
    this.mirrorStickiness = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Скільки після відповіді дзеркала першим питати знову дзеркало. Сервер опитує
  /// джерело раз на 10 с і може відставати від дзеркала: якби наступну відповідь дав
  /// сервер, тривога, яку вже показало дзеркало, на мить «зникла» б. За 20 с сервер
  /// гарантовано наздоганяє.
  final Duration mirrorStickiness;

  final RegionApi server;
  final MirrorApi? mirror;
  final Future<RegionPlaces> Function(String uid)? places;
  /// Скільки чекати на швидкий сервер, перш ніж спитати дзеркало. Поки невідомо,
  /// чи сервер не спить (перший запит), і поки він повільний чи недоступний, — не чекати.
  final Duration hedgeAfter;

  /// Міста й канали: вбудована база та сама, що на сервері, тож типово — одразу з неї.
  final Duration placesHedgeAfter;

  /// Чи сервер зараз відповідає швидко. null — ще невідомо (перший запит після
  /// запуску): тоді, як і поки сервер спить чи падає, обидва джерела питаються одразу.
  bool? _serverFast;

  /// Коли востаннє показано відповідь дзеркала.
  DateTime? _mirrorShownAt;

  Duration get _statusHedge => _serverFast == true ? hedgeAfter : Duration.zero;

  bool get _preferMirror {
    final at = _mirrorShownAt;
    return at != null && _clock().difference(at) < mirrorStickiness;
  }

  /// Статус із двох джерел: див. опис класу, [mirrorStickiness] і [_serverFast].
  Future<T> _status<T>(Future<T> Function() fromServer, Future<T> Function()? fromMirror) async {
    if (fromMirror == null) {
      return fromServer();
    }
    final watch = Stopwatch()..start();
    Future<T> askServer() => fromServer().then(
      (value) {
        _serverFast = watch.elapsed < hedgeAfter;
        return value;
      },
      onError: (Object error, StackTrace stack) {
        _serverFast = false;
        Error.throwWithStackTrace(error, stack);
      },
    );
    Object? mirrorValue;
    Future<T> askMirror() => fromMirror().then((value) => mirrorValue = value);
    final value = _preferMirror
        ? await hedge(askMirror, askServer, after: hedgeAfter)
        : await hedge(askServer, askMirror, after: _statusHedge);
    if (identical(value, mirrorValue)) {
      _mirrorShownAt = _clock();
    }
    return value;
  }

  /// Джерело, з яким останній раз відповів сервер. Ідентифікатори громад і районів
  /// у вбудованій базі — від дзеркала; якщо сервер перейде на інше джерело,
  /// вони не збігатимуться, і застосунок не повинен через це казати «тривоги немає».
  String? _serverSource;

  @override
  Future<MapStatus> fetchMap() => _status(
    () => server.fetchMap().then((v) => _remember(v, v.source)),
    mirror?.fetchMap,
  );

  @override
  Future<RegionStatus> fetchRegion(String uid) {
    final mirror = this.mirror;
    return _status(
      () => server.fetchRegion(uid).then((v) => _remember(v, v.source)),
      mirror == null ? null : () => mirror.fetchRegion(uid),
    );
  }

  @override
  Future<List<Channel>> fetchChannels(String uid) => server.fetchChannels(uid);

  @override
  Future<RegionPlaces> fetchPlaces(String uid) {
    final places = this.places;
    return hedge(
      () => server.fetchPlaces(uid),
      places == null ? null : () => places(uid).then(_matchingIds),
      after: placesHedgeAfter,
    );
  }

  T _remember<T>(T value, SourceInfo source) {
    _serverSource = source.name;
    return value;
  }

  RegionPlaces _matchingIds(RegionPlaces places) {
    final source = _serverSource;
    if (source == null || source == MirrorApi.sourceName) {
      return places;
    }
    return places.withoutAreaIds();
  }
}

/// Перший успішний результат з двох джерел: [primary] одразу, [fallback] — через [after]
/// або щойно [primary] відповів помилкою. Якщо не вдалося обом — помилка [primary].
Future<T> hedge<T>(
  Future<T> Function() primary,
  Future<T> Function()? fallback, {
  required Duration after,
}) {
  if (fallback == null) {
    return primary();
  }
  final Future<T> Function() secondary = fallback;
  final result = Completer<T>();
  var running = 0;
  var fallbackStarted = false;
  Object? primaryError;
  StackTrace? primaryStack;
  Object? fallbackError;
  StackTrace? fallbackStack;
  Timer? timer;

  void finishIfAllFailed() {
    if (running > 0 || result.isCompleted || !fallbackStarted) {
      return;
    }
    final error = primaryError ?? fallbackError!;
    result.completeError(error, primaryError != null ? primaryStack : fallbackStack);
  }

  void startFallback() {
    if (fallbackStarted || result.isCompleted) {
      return;
    }
    fallbackStarted = true;
    timer?.cancel();
    running++;
    Future<T>.sync(secondary).then(
      (value) {
        running--;
        if (!result.isCompleted) {
          result.complete(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        running--;
        fallbackError = error;
        fallbackStack = stack;
        finishIfAllFailed();
      },
    );
  }

  running++;
  Future<T>.sync(primary).then(
    (value) {
      running--;
      timer?.cancel();
      if (!result.isCompleted) {
        result.complete(value);
      }
    },
    onError: (Object error, StackTrace stack) {
      running--;
      primaryError = error;
      primaryStack = stack;
      startFallback();
      finishIfAllFailed();
    },
  );
  if (!result.isCompleted) {
    timer = Timer(after, startFallback);
  }
  return result.future;
}

/// Дерево регіонів дзеркала з ресурсів застосунку.
Future<MirrorTree> loadMirrorTree([AssetBundle? bundle]) async {
  final text = await (bundle ?? rootBundle).loadString('assets/alerts/regions.json');
  return MirrorTree.fromJson(jsonDecode(text));
}

/// База міст і каналів області з ресурсів застосунку: та сама, що на сервері.
Future<RegionPlaces> loadBundledPlaces(String uid, [AssetBundle? bundle]) async {
  final String text;
  try {
    text = await (bundle ?? rootBundle).loadString('assets/places/$uid.json');
  } catch (_) {
    // Ресурсу немає (FlutterError): для цього регіону бази в застосунку немає.
    throw const ApiException(ApiErrorKind.server);
  }
  try {
    return RegionPlaces.fromJson(jsonDecode(text));
  } on FormatException {
    throw const ApiException(ApiErrorKind.badResponse);
  }
}
