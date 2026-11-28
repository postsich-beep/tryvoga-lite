import 'dart:convert';
import 'dart:io';

import 'package:chutky/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const base = 'https://example.test/releases';

/// Android у тестах: номер встановленої збірки й тека для завантаження.
class FakePlatform implements UpdatePlatform {
  FakePlatform({required this.installed, required this.dir});

  int installed;
  final Directory dir;

  /// Чи дозволено встановлення з цього застосунку.
  bool allowed = true;

  /// Який номер збірки «прочитає» Android із завантаженого файла.
  int downloadedCode = 13;
  int installCalls = 0;

  @override
  Future<int> versionCode() async => installed;

  @override
  Future<String> updateDir() async => dir.path;

  /// Якщо задано — номер збірки «читається» з вмісту файла (щоб відрізнити старий файл від нового).
  int Function(List<int> bytes)? codeOf;

  @override
  Future<int> apkVersionCode() async {
    final file = File('${dir.path}/${UpdateService.fileName}');
    if (!file.existsSync()) {
      return -1;
    }
    return codeOf?.call(file.readAsBytesSync()) ?? downloadedCode;
  }

  /// Android 12+: оновлення стає без вікон, після згортання застосунку.
  bool silentMode = false;
  int onLeaveCalls = 0;
  String? lastSha;

  @override
  Future<String> install({int? code, String? sha256, String? notes}) async {
    installCalls++;
    lastSha = sha256;
    return allowed ? 'started' : 'permission';
  }

  @override
  Future<bool> silent() async => silentMode && allowed;

  @override
  Future<void> installOnLeave({int? code, String? sha256, String? notes}) async {
    onLeaveCalls++;
    lastSha = sha256;
  }

  /// Події Android-частини (фон знайшов версію, встановлення не вдалося).
  void Function(String event)? onEvent;

  @override
  void listenForEvents(void Function(String event) onEvent) => this.onEvent = onEvent;

  /// Застосунок відкрили з повідомлення «Вийшла нова версія».
  bool requested = false;
  void Function()? onRequest;

  @override
  Future<bool> takeUpdateRequest() async {
    final value = requested;
    requested = false;
    return value;
  }

  @override
  void listenForRequests(void Function() onRequest) => this.onRequest = onRequest;
}

void main() {
  late Directory dir;
  late FakePlatform platform;
  late DateTime now;
  late List<String> requests;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('chutky_update_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    platform = FakePlatform(installed: 12, dir: dir);
    now = DateTime.utc(2026, 11, 24, 21, 0);
    requests = [];
  });

  UpdateService service({
    Object? version = const {'code': 13, 'name': '0.1.0+13'},
    int versionStatus = 200,
    int apkStatus = 200,
    List<int> apk = const [1, 2, 3, 4, 5],
  }) {
    final client = MockClient((request) async {
      requests.add(request.url.toString());
      if (request.url.path.endsWith('version.json')) {
        return http.Response.bytes(utf8.encode(jsonEncode(version)), versionStatus);
      }
      return http.Response.bytes(apk, apkStatus);
    });
    final created = UpdateService(
      platform: platform,
      client: client,
      baseUrl: base,
      clock: () => now,
    );
    addTearDown(created.dispose);
    return created;
  }

  test('новіша збірка пропонується до оновлення', () async {
    final updates = service();

    await updates.check();

    expect(updates.stage, UpdateStage.available);
    expect(updates.newCode, 13);
    expect(updates.newName, '0.1.0+13');
    expect(requests, ['$base/version.json']);
  });

  test('«Що нового» з файла версії', () async {
    final updates = service(
      version: const {'code': 13, 'name': '0.1.0+13', 'notes': '  • Швидше.\n• Новини.  '},
    );
    await updates.check();
    expect(updates.newNotes, '• Швидше.\n• Новини.');

    final plain = service(version: const {'code': 14, 'notes': '   '});
    await plain.check();
    expect(plain.newNotes, isNull);
  });

  test('відкрили з повідомлення «Вийшла нова версія» — оновлення одразу', () async {
    platform.requested = true;
    final updates = service();

    await updates.start();

    expect(platform.installCalls, 1);
    expect(updates.stage, UpdateStage.installing);
    expect(requests, ['$base/version.json', '$base/${UpdateService.fileName}']);
  });

  test('звичайний запуск — лише перевірка; повідомлення натиснули пізніше — оновлення', () async {
    final updates = service();

    await updates.start();
    expect(updates.stage, UpdateStage.available);
    expect(platform.installCalls, 0);

    platform.onRequest!();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(platform.installCalls, 1);
  });

  test('та сама або старіша збірка не пропонується', () async {
    platform.installed = 13;
    final updates = service();

    await updates.check();

    expect(updates.stage, UpdateStage.none);
    expect(updates.newCode, isNull);
  });

  test('недоступне сховище чи зіпсований файл версії не заважають роботі', () async {
    for (final updates in [
      service(versionStatus: 404),
      service(version: 'текст'),
      service(version: const {'code': 'тринадцять'}),
      service(version: const <Object>[]),
    ]) {
      await updates.check();

      expect(updates.stage, UpdateStage.none);
    }
  });

  test('без зв\'язку перевірка мовчки пропускається', () async {
    final updates = UpdateService(
      platform: platform,
      client: MockClient((_) async => throw http.ClientException('немає мережі')),
      baseUrl: base,
    );
    addTearDown(updates.dispose);

    await updates.check();

    expect(updates.stage, UpdateStage.none);
  });

  test('перевірка не частіша ніж раз на пів години, якщо не просити окремо', () async {
    final updates = service();

    await updates.check();
    await updates.check();
    expect(requests, hasLength(1));

    now = now.add(const Duration(minutes: 31));
    await updates.check();
    expect(requests, hasLength(2));

    await updates.check(force: true);
    expect(requests, hasLength(3));
  });

  test('оновлення завантажує файл і відкриває встановлення', () async {
    final updates = service(apk: List<int>.generate(5000, (i) => i % 251));
    final stages = <UpdateStage>[];
    updates.addListener(() => stages.add(updates.stage));
    await updates.check();

    await updates.update();

    final file = File('${dir.path}/chutky.apk');
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), 5000);
    expect(File('${dir.path}/chutky.apk.part').existsSync(), isFalse);
    expect(requests.last, '$base/chutky.apk');
    expect(platform.installCalls, 1);
    expect(updates.stage, UpdateStage.installing);
    expect(updates.progress, 1);
    expect(stages, containsAllInOrder([
      UpdateStage.available,
      UpdateStage.downloading,
      UpdateStage.installing,
    ]));
  });

  test('уже завантажений файл не завантажується вдруге', () async {
    final updates = service();
    await updates.check();
    File('${dir.path}/chutky.apk').writeAsBytesSync([1, 2, 3]);

    await updates.update();

    expect(requests, ['$base/version.json']);
    expect(platform.installCalls, 1);
  });

  test('без дозволу Android застосунок чекає й продовжує після повернення', () async {
    platform.allowed = false;
    final updates = service();
    await updates.check();

    await updates.update();
    expect(updates.stage, UpdateStage.permission);

    platform.allowed = true;
    await updates.onResumed();

    expect(updates.stage, UpdateStage.installing);
    expect(platform.installCalls, 2);
    // Файл завантажено один раз.
    expect(requests.where((url) => url.endsWith('chutky.apk')), hasLength(1));
  });

  test('чужий або не новіший файл не встановлюється', () async {
    platform.downloadedCode = 12;
    final updates = service();
    await updates.check();

    await updates.update();

    expect(updates.stage, UpdateStage.failed);
    expect(platform.installCalls, 0);
  });

  test('помилка завантаження показується, і спробу можна повторити', () async {
    final updates = service(apkStatus: 404);
    await updates.check();

    await updates.update();

    expect(updates.stage, UpdateStage.failed);
    expect(platform.installCalls, 0);
    expect(File('${dir.path}/chutky.apk').existsSync(), isFalse);
  });

  test('якщо встановлення скасовано, пропозиція з\'являється знову', () async {
    final updates = service();
    await updates.check();
    await updates.update();
    expect(updates.stage, UpdateStage.installing);

    await updates.onResumed();

    expect(updates.stage, UpdateStage.available);
  });

  test('без нової версії оновлювати нічого', () async {
    platform.installed = 13;
    final updates = service();
    await updates.check();

    await updates.update();

    expect(updates.stage, UpdateStage.none);
    expect(platform.installCalls, 0);
  });

  test('Android 12+: файл готовий, оновлення стане після згортання; «Зараз» — одразу', () async {
    platform.silentMode = true;
    final updates = service();
    await updates.check();

    await updates.update();

    expect(updates.stage, UpdateStage.ready);
    expect(updates.silent, isTrue);
    expect(platform.onLeaveCalls, 1);
    expect(platform.installCalls, 0);

    // Повернення в застосунок не скасовує готовності й не перевіряє вдруге.
    await updates.onResumed();
    expect(updates.stage, UpdateStage.ready);

    await updates.restartNow();
    expect(platform.installCalls, 1);
    expect(updates.stage, UpdateStage.installing);
  });

  test('SHA-256 і розмір з файла версії передаються на перевірку', () async {
    final sha = 'ab' * 32;
    final updates = service(
      version: {'code': 13, 'sha256': sha.toUpperCase(), 'size': 5},
    );
    await updates.check();
    expect(updates.newSize, 5);

    await updates.update();

    expect(platform.lastSha, sha);
  });

  test('обірване завантаження — помилка, файл не лишається', () async {
    final updates = UpdateService(
      platform: platform,
      baseUrl: base,
      client: MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'code': 13}))),
            200,
          );
        }
        // Сервер обіцяв 10 000 байтів, а віддав 4 000.
        return http.StreamedResponse(Stream.value(List<int>.filled(4000, 7)), 200, contentLength: 10000);
      }),
    );
    addTearDown(updates.dispose);
    await updates.check();

    await updates.update();

    expect(updates.stage, UpdateStage.failed);
    expect(platform.installCalls, 0);
    expect(File('${dir.path}/chutky.apk').existsSync(), isFalse);
    expect(File('${dir.path}/chutky.apk.ui.part').existsSync(), isFalse);
  });

  test('файл старішої збірки з минулої спроби завантажується заново', () async {
    // Лишився файл збірки 13 (3 байти), а вийшла 14 (сервер віддає 5 байтів).
    platform.codeOf = (bytes) => bytes.length == 3 ? 13 : 14;
    File('${dir.path}/chutky.apk').writeAsBytesSync([1, 2, 3]);
    final updates = service(version: const {'code': 14});
    await updates.check();

    await updates.update();

    expect(requests.where((url) => url.endsWith('chutky.apk')), hasLength(1));
    expect(File('${dir.path}/chutky.apk').lengthSync(), 5);
    expect(updates.stage, UpdateStage.installing);
  });

  test('фон знайшов нову версію, поки застосунок відкрито, — перевірка одразу', () async {
    final updates = service();
    await updates.start();
    expect(requests, hasLength(1));

    platform.onEvent!('found');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(requests, hasLength(2));
  });

  test('Android не встановив (інший ключ) — видно причину; скасування — знову пропозиція', () async {
    final updates = service();
    await updates.start();
    await updates.update();

    platform.onEvent!('failed:conflict');
    expect(updates.stage, UpdateStage.failed);
    expect(updates.failure, 'conflict');
    expect(updates.failureText, contains('іншим ключем'));

    platform.onEvent!('failed:aborted');
    expect(updates.stage, UpdateStage.available);
  });

  test('оновлення статусу карти перевіряє версію не частіше ніж раз на 30 хв', () async {
    final updates = service();
    updates.tick();
    await Future<void>.delayed(Duration.zero);
    expect(requests, isEmpty, reason: 'до першої перевірки після запуску tick нічого не робить');

    await updates.start();
    updates.tick();
    await Future<void>.delayed(Duration.zero);
    expect(requests, hasLength(1));

    now = now.add(const Duration(minutes: 31));
    updates.tick();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requests, hasLength(2));
  });
}
