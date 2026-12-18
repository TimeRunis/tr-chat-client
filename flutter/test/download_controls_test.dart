import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/file_api.dart';
import 'package:tr_chat/domain/downloads.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

void main() {
  const file = Attachment('a', 'a.txt', 6, 'text/plain');
  const other = Attachment('b', 'b.txt', 3, 'text/plain');
  final room = Conversation.fromJson(summary());
  late AttachmentCache cache;
  late FileApi files;
  late HttpServer server;
  late Directory root;
  late List<String?> ranges;
  late Completer<void> ready;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-resume-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    files = FileApi(Uri.parse('http://127.0.0.1:${server.port}'), () => {});
    cache = AttachmentCache(root, files);
    ranges = [];
    ready = Completer();
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path.endsWith('/thumbnail')) {
        response.statusCode = 404;
        await response.close();
        return;
      }
      if (request.uri.path.contains('/b/')) {
        response.write('xyz');
        await response.close();
        return;
      }
      final range = request.headers.value('range');
      ranges.add(range);
      if (ranges.length == 1) {
        response.bufferOutput = false;
        response.contentLength = 6;
        response.add('abc'.codeUnits);
        await response.flush();
        return;
      }
      if (range == 'bytes=3-') {
        response.statusCode = 206;
        response.headers.set('content-range', 'bytes 3-5/6');
        response.write('def');
      } else {
        response.write('abcdef');
      }
      await response.close();
    });
  });
  tearDown(() async {
    await cache.close();
    files.close();
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  Future<File> begin() => cache.original(
    room,
    file,
    background: true,
    progress: (p) {
      if (p == .5 && !ready.isCompleted) ready.complete();
    },
  );

  test(
    'pause frees a slot and resumes the same download using Range',
    () async {
      final result = begin();
      await ready.future.timeout(const Duration(seconds: 4));
      final queue = cache.downloads;
      final item = queue.active.single;
      final next = cache.warm(room, other);
      queue.manage(DownloadAction.pause, item);
      await next.timeout(const Duration(seconds: 4));
      expect(queue.paused.single.received, 3);
      expect(await (await cache.lookup(room, other))!.readAsString(), 'xyz');
      queue.manage(DownloadAction.resume, item);
      expect(await (await result).readAsString(), 'abcdef');
      expect(ranges, [null, 'bytes=3-']);
      expect(queue.isEmpty, isTrue);
    },
  );

  test('quick pause / resume does not start two partial writers', () async {
    final result = begin();
    await ready.future.timeout(const Duration(seconds: 4));
    cache.downloads
      ..manage(DownloadAction.pause)
      ..manage(DownloadAction.resume);
    expect(
      await (await result.timeout(const Duration(seconds: 4))).readAsString(),
      'abcdef',
    );
    expect(ranges, [null, 'bytes=3-']);
  });

  test('a missing thumbnail never queues an original or resumes it', () async {
    await expectLater(
      cache.thumbnail(room, file),
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 404)),
    );
    final queue = cache.downloads;
    expect(queue.isEmpty, isTrue);
    expect(ranges, isEmpty);
    final result = begin();
    await ready.future.timeout(const Duration(seconds: 4));
    expect(queue.summary.received, 3);
    queue.manage(DownloadAction.pause);
    await expectLater(
      cache.thumbnail(room, file),
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 404)),
    );
    await cache
        .clear({CacheKind.thumbnail})
        .timeout(const Duration(seconds: 3));
    expect(queue.paused.single.file, file);
    expect(await (await cache.original(room, file)).readAsString(), 'abcdef');
    expect(await result, isA<File>());
    expect(ranges, [null, 'bytes=3-']);
  });

  test('cancel blocks automatic requeue until explicit open', () async {
    final result = begin();
    await ready.future.timeout(const Duration(seconds: 4));
    final cancelled = expectLater(
      result,
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 499)),
    );
    cache.downloads.manage(DownloadAction.cancel);
    await cancelled;
    await cache.warm(room, file);
    expect(cache.downloads.isEmpty, isTrue);
    expect(ranges, [null]);
    expect(await (await cache.original(room, file)).readAsString(), 'abcdef');
    expect(ranges, [null, 'bytes=3-']);
  });

  test('cancelling paused and waiting jobs settles all clients', () async {
    final result = begin();
    await ready.future.timeout(const Duration(seconds: 4));
    final cancelled = expectLater(result, throwsA(isA<ChatError>()));
    final next = cache.warm(room, other);
    final queue = cache.downloads;
    for (var i = 0; i < 50 && queue.waiting.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(queue.waiting.single.file, other);
    queue.manage(DownloadAction.pause);
    expect(queue.paused, hasLength(2));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    queue.manage(DownloadAction.cancel);
    await Future.wait([cancelled, next]).timeout(const Duration(seconds: 4));
    expect(queue.isEmpty, isTrue);
    expect(await cache.lookup(room, other), isNull);
  });
}
