import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Заголовок, за яким власники джерел бачать, хто до них ходить, і можуть написати.
const userAgent = 'Vidbii/1 (+https://github.com/postsich-beep/tryvoga-lite)';

/// HTTP-клієнт, що тримає з'єднання між опитуваннями.
///
/// dart:io закриває простійне з'єднання через 15 с, а застосунок опитує саме раз
/// на 15 с: майже кожне опитування заново робило TCP і TLS (у мобільній мережі
/// 0,1–0,5 с). Мертва мережа (укриття, ліфт) дає відмову за 4 с, а не за 10.
http.Client keepAliveClient() {
  final io = HttpClient()
    ..idleTimeout = const Duration(seconds: 90)
    ..connectionTimeout = const Duration(seconds: 4)
    ..userAgent = userAgent;
  return IOClient(io);
}
