import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Чому не вдалося отримати дані.
enum ApiErrorKind {
  /// Немає зв'язку із сервером або він не відповів вчасно.
  offline,

  /// Сервер працює, але свіжих даних від джерела не має.
  noData,

  /// Джерело не має даних про цей регіон.
  notCovered,

  /// На сервері не налаштовано джерело.
  notConfigured,

  /// Сервер відповів помилкою.
  server,

  /// Відповідь сервера не вдалося розібрати.
  badResponse,
}

class ApiException implements Exception {
  const ApiException(this.kind);

  final ApiErrorKind kind;

  @override
  String toString() => 'ApiException(${kind.name})';
}

/// Те, що екранам потрібно від сервера. Тести підставляють власну реалізацію.
abstract interface class RegionApi {
  Future<MapStatus> fetchMap();

  Future<RegionStatus> fetchRegion(String uid);

  Future<List<Channel>> fetchChannels(String uid);

  /// Міста області з їхніми каналами й сайтами. Старий сервер відповідає помилкою.
  Future<RegionPlaces> fetchPlaces(String uid);
}

/// Клієнт сервера «Відбій». Застосунок звертається лише до нього:
/// ключів сторонніх API у застосунку немає.
class ApiClient implements RegionApi {
  ApiClient({
    required String baseUrl,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _base = baseUrl.endsWith('/')
           ? baseUrl.substring(0, baseUrl.length - 1)
           : baseUrl,
       _http = httpClient ?? http.Client();

  final String _base;
  final http.Client _http;
  final Duration timeout;

  @override
  Future<MapStatus> fetchMap() async {
    final data = await _get('/v1/map');
    return _parse(() => MapStatus.fromJson(data));
  }

  @override
  Future<RegionStatus> fetchRegion(String uid) async {
    final data = await _get('/v1/regions/$uid');
    return _parse(() => RegionStatus.fromJson(data));
  }

  @override
  Future<List<Channel>> fetchChannels(String uid) async {
    final data = await _get('/v1/regions/$uid/channels');
    return _parse(() => Channel.listFromJson(data));
  }

  @override
  Future<RegionPlaces> fetchPlaces(String uid) async {
    final data = await _get('/v1/regions/$uid/places');
    return _parse(() => RegionPlaces.fromJson(data));
  }

  void close() => _http.close();

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const ApiException(ApiErrorKind.badResponse);
    }
  }

  Future<Object?> _get(String path) async {
    final http.Response response;
    try {
      response = await _http
          .get(Uri.parse('$_base$path'), headers: {'Accept': 'application/json'})
          .timeout(timeout);
    } on Exception {
      // Обрив зв'язку, помилка DNS чи TLS, вичерпаний час очікування.
      throw const ApiException(ApiErrorKind.offline);
    }

    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }

    if (response.statusCode == 200) {
      if (body == null) {
        throw const ApiException(ApiErrorKind.badResponse);
      }
      return body;
    }
    throw ApiException(_errorKind(response.statusCode, body));
  }

  static ApiErrorKind _errorKind(int statusCode, Object? body) {
    String? code;
    if (body is Map<String, dynamic>) {
      final detail = body['detail'];
      if (detail is Map<String, dynamic> && detail['code'] is String) {
        code = detail['code'] as String;
      }
    }
    switch (code) {
      case 'region_not_covered':
        return ApiErrorKind.notCovered;
      case 'not_configured':
        return ApiErrorKind.notConfigured;
      case 'no_data':
      case 'too_old':
        return ApiErrorKind.noData;
    }
    return ApiErrorKind.server;
  }
}
