import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/retry.dart';

/// Номер збірки (app.yml передає `--dart-define=BUILD_NUMBER=…`).
const buildNumber = String.fromEnvironment('BUILD_NUMBER', defaultValue: 'dev');

/// Заголовок, за яким власники джерел бачать, хто до них ходить і з якої збірки,
/// і можуть написати.
const userAgent = 'Vidbii/$buildNumber (+https://github.com/postsich-beep/tryvoga-lite)';

/// HTTP-клієнт, що тримає з'єднання між опитуваннями.
///
/// dart:io закриває простійне з'єднання через 15 с, а застосунок опитує саме раз
/// на 15 с: майже кожне опитування заново робило TCP і TLS (у мобільній мережі
/// 0,1–0,5 с). 35 с покривають два опитування, але не довгу паузу у фоні, після
/// якої з'єднання в пулі могло вже померти (зміна мережі). Якщо з'єднання все ж
/// виявилося мертвим, запит одразу повторюється новим з'єднанням.
/// 8 с на з'єднання з TLS — щоб слабка мережа в укритті не перетворювалася
/// на «не працює ніколи» (консиліум, 12-opponent O-05).
http.Client keepAliveClient() {
  final io = HttpClient()
    ..idleTimeout = const Duration(seconds: 35)
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = userAgent;
  return RetryClient(
    IOClient(io),
    retries: 1,
    when: (_) => false,
    whenError: (error, _) => error is http.ClientException || error is SocketException,
    delay: (_) => Duration.zero,
  );
}
