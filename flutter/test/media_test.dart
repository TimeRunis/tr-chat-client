import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/application/external_share.dart';
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/local_files.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

class _Files extends PreviewFiles {
  int previews = 0, downloads = 0;
  bool broken = false;
  Completer<void>? started;
  @override
  Future<Uint8List> thumbnail(String id, CancelToken cancel) async {
    previews++;
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<String?> download(
    Attachment file,
    File target,
    CancelToken token,
    void Function(double) progress,
  ) async {
    downloads++;
    if (started != null && !started!.isCompleted) {
      progress(1 / file.size);
      started!.complete();
      await token.whenCancel;
      throw const ChatError('已取消', 499);
    }
    await target.writeAsString(broken ? 'a' : 'abc');
    progress(1);
    return null;
  }
}

class _Unavailable extends PreviewApi {
  _Unavailable(this.status);
  final int status;
  @override
  Future<Person> identity() async => throw ChatError('unavailable', status);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Files api;
  late AttachmentCache cache;
  final room = Conversation.fromJson(summary());
  const photo = Attachment('a', '../sea.jpg', 3, 'image/jpeg');
  const video = Attachment('b', 'movie.mp4', 3, 'video/mp4');
  const document = Attachment('c', 'example.txt', 3, 'text/plain');
  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-media-');
    api = _Files();
    cache = AttachmentCache(root, api);
  });
  tearDown(() async {
    await cache.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('dropping a photo defaults to WebP, Shift keeps bytes and documents stay intact', () async {
    final source = await File(
      'tool/media/flutter_assets/preview/gecko-320-213.jpg',
    ).copy('${root.path}/测试 照片.JPG');
    final before = await source.readAsBytes();
    final compressed = await LocalFiles.prepareDrop(
      source.path,
      original: false,
      support: root,
    );
    final original = await LocalFiles.prepareDrop(
      source.path,
      original: true,
      support: root,
    );
    expect(compressed.name, '测试 照片.webp');
    expect(compressed.thumbnail, isNotEmpty);
    expect(original.name, '测试 照片.JPG');
    expect(await File(original.path).readAsBytes(), before);
    expect(await source.readAsBytes(), before);
    final doc = await File('${root.path}/文件.txt').writeAsString('保留原文件');
    final staged = await LocalFiles.prepareDrop(
      doc.path,
      original: false,
      support: root,
    );
    expect(staged.thumbnail, isNull);
    expect(await File(staged.path).readAsString(), '保留原文件');
    expect(await doc.readAsString(), '保留原文件');
    final empty = await File('${root.path}/empty').create();
    for (final path in [root.path, empty.path, '${root.path}/unknown']) {
      await expectLater(
        LocalFiles.prepareDrop(path, original: false, support: root),
        throwsA(isA<ChatError>()),
      );
    }
  });

  test('Photoshop documents and undecodable images keep their bytes as files across retries', () async {
    for (final name in ['图层.PSD', '大画布.psb', '无法解码.jpg']) {
      final source = await File('${root.path}/$name')
          .writeAsString('8BPS-opaque-document');
      final staged = await LocalFiles.prepare(
        source,
        name,
        compress: true,
        mediaType: FileCategory.image,
        thumbnail: Uint8List.fromList([1, 2]),
        support: root,
      );
      final restored = PendingFile.fromJson(jsonDecode(jsonEncode(staged)));
      for (final file in [staged, restored]) {
        expect(file.name, name);
        expect(file.mime, 'application/octet-stream');
        expect(file.category, FileCategory.file);
        expect(file.thumbnail, isNull);
        expect(file.isAnimated, isFalse);
        expect(await File(file.path).readAsBytes(), await source.readAsBytes());
      }
    }
    const legacy = Attachment('a', '图层.psd', 123, 'image/vnd.adobe.photoshop');
    expect(legacy.preview, '[文件] 图层.psd');
  });

  test('encode existing JPEG as WebP without changing source and allow byte-exact originals', () async {
    final source = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
    final before = await source.readAsBytes();
    final upload = await LocalFiles.prepare(
      source,
      '壁虎.照片.JPG',
      compress: true,
      support: root,
    );
    expect(upload.name, '壁虎.照片.webp');
    expect(upload.category, FileCategory.image);
    expect(upload.thumbnail, isNotEmpty);
    final restored = PendingFile.fromJson(jsonDecode(jsonEncode(upload)));
    expect(restored.thumbnail, isNull);
    await restored.loadThumbnail();
    expect(restored.thumbnail, upload.thumbnail);
    final bytes = await File(upload.path).readAsBytes();
    expect(upload.size, bytes.length);
    expect(ascii.decode(bytes.sublist(8, 12)), 'WEBP');
    final image = img.decodeWebP(bytes)!;
    expect([image.width, image.height], [320, 213]);
    final original = await LocalFiles.prepare(
      source,
      '原片.jpg',
      compress: false,
      support: root,
    );
    expect(original.name, '原片.jpg');
    expect(await File(original.path).readAsBytes(), before);
    expect(await source.readAsBytes(), before);
  });

  test(
    'WebP reduces the existing sunset photo without modifying dimensions',
    () async {
      final source = File(
        'tool/media/flutter_assets/preview/elephant-660-480.jpg',
      );
      final upload = await LocalFiles.prepare(
        source,
        'elephant.jpg',
        compress: true,
        support: root,
      );
      expect(upload.size, lessThan(await source.length()));
      final decoded = img.decodeWebP(await File(upload.path).readAsBytes())!;
      expect([decoded.width, decoded.height], [660, 480]);
    },
  );

  test(
    'confirmed uploads reuse local thumbnails and originals offline',
    () async {
      final preview = PreviewApi();
      addTearDown(preview.close);
      final repo = ChatRepository(
        preview,
        me,
        Outbox(MemoryStore(), 'test'),
        cache: cache,
      );
      final t = repo.put(room)..merge([]);
      final upload =
          await LocalFiles.prepare(
              File('tool/media/flutter_assets/preview/elephant-660-480.jpg'),
              'elephant.jpg',
              compress: false,
              support: root,
            )
            ..fileId = 'uploaded';
      final bytes = upload.thumbnail!;
      final thumb = img.decodePng(bytes)!;
      expect(thumb.width, 480);
      expect(thumb.height / thumb.width, closeTo(480 / 660, .005));
      final attachment = Attachment(
        'uploaded',
        upload.name,
        upload.size,
        'image/jpeg',
      );
      final outgoing = Outgoing(
        room.id,
        room.membership,
        'send',
        '',
        DateTime.now(),
        file: upload,
      );
      repo.outbox.items['send'] = outgoing;
      t.pending.add(outgoing);
      expect(
        repo.accept(
          t,
          Message(
            'id',
            room.id,
            me.id,
            'send',
            '',
            DateTime.now(),
            1,
            file: attachment,
          ),
        ),
        isTrue,
      );
      expect(repo.sentPreview(attachment), same(bytes));
      expect(await cache.thumbnail(room, attachment), bytes);
      expect(
        await (await cache.original(room, attachment)).length(),
        upload.size,
      );
      expect(api.previews, 0);
      expect(api.downloads, 0);
      await cache.close();
      cache = AttachmentCache(root, api)..localOnly = true;
      expect(await cache.thumbnail(room, attachment), bytes);
    },
  );

  test(
    'summary, history, push and group files never prefetch originals',
    () async {
      final server = PreviewApi();
      final repo = ChatRepository(
        server,
        me,
        Outbox(MemoryStore(), 'inbox'),
        cache: cache,
      );
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      Message item(int seq, Attachment file) => Message(
        'm$seq',
        room.id,
        lin.id,
        'c$seq',
        '',
        DateTime.now(),
        seq,
        file: file,
      );
      final files = [item(1, photo), item(2, video), item(3, document)];
      server.messages[room.id] = files;
      server.rows.add(summary(latest: 3, last: files.last));
      await repo.refresh();
      final t = repo.rooms[room.id]!;
      await repo.history(t);
      repo.accept(
        t,
        item(4, const Attachment('d', 'incoming.jpg', 3, 'image/jpeg')),
      );
      expect(
        (await chat.groupFiles(t, FileCategory.all, null)).items,
        hasLength(3),
      );
      expect(api.previews, 0);
      expect(await cache.thumbnail(t.room, photo), [1, 2, 3]);
      expect(await cache.thumbnail(t.room, video), [1, 2, 3]);
      expect(api.previews, 2);
      expect(cache.downloads.isEmpty, isTrue);
      expect(api.downloads, 0);
      await chat.original(t, photo, (_) {});
      expect(api.downloads, 1);
      expect(await cache.lookup(t.room, video), isNull);
      expect(await cache.lookup(t.room, document), isNull);
    },
  );

  test(
    'network list excludes cached files, local copies and thumbnails',
    () async {
      await cache.warm(room, document);
      api.started = Completer();
      final slow = cache.warm(room, video);
      await api.started!.future;
      final queue = cache.downloads;
      expect(queue.active.single.file, video);
      expect(queue.active.single.received, 1);
      expect(queue.active.single.conversation, room.title);
      final queued = cache.warm(room, photo);
      final duplicate = cache.warm(room, photo);
      await cache.thumbnail(room, photo);
      await cache.warm(room, document).timeout(const Duration(seconds: 2));
      expect(queue.waiting.single.file, photo);
      expect(queue.active.single.file, video);
      final source = await File('${root.path}/source').writeAsString('xyz');
      await cache.warm(room, photo, source: source);
      await Future.wait([queued, duplicate]);
      expect(queue.waiting, isEmpty);
      expect(queue.active.single.file, video);
      expect(api.downloads, 2);
      await cache.stopTransfers(room);
      await slow;
      expect(queue.active, isEmpty);
      expect(queue.waiting, isEmpty);
    },
  );

  test('opening a queued photo bypasses a slow background download', () async {
    api.started = Completer();
    final slow = cache.warm(room, video);
    await api.started!.future;
    final queued = cache.warm(room, photo);
    expect(await cache.thumbnail(room, photo), [1, 2, 3]);
    expect(api.downloads, 1);
    final opened = await cache
        .original(room, photo)
        .timeout(const Duration(seconds: 2));
    expect(await opened.readAsString(), 'abc');
    await queued;
    expect(api.downloads, 2);
    await cache.stopTransfers(room);
    await slow;
  });

  test(
    'sent photos reach disk even while a background download stalls',
    () async {
      api.started = Completer();
      final slow = cache.warm(room, video);
      await api.started!.future;
      final source = await File('${root.path}/sent.jpg').writeAsString('xyz');
      final queued = cache.warm(room, photo);
      await cache
          .warm(room, photo, source: source)
          .timeout(const Duration(seconds: 2));
      await queued;
      expect(await (await cache.lookup(room, photo))!.readAsString(), 'xyz');
      expect(api.downloads, 1);
      await cache.stopTransfers(room);
      await slow;
    },
  );

  test(
    'prefetch and viewer share originals and thumbnails across restarts',
    () async {
      await Future.wait([
        cache.warm(room, photo),
        cache.warm(room, video),
        cache.warm(room, document),
        cache.warm(room, photo),
        cache.original(room, photo),
        cache.thumbnail(room, video),
      ]);
      expect(api.downloads, 3);
      expect(api.previews, 2);
      final initial = await cache.usage();
      expect(
        initial.keys,
        unorderedEquals([
          CacheKind.image,
          CacheKind.video,
          CacheKind.file,
          CacheKind.thumbnail,
        ]),
      );
      expect(initial[CacheKind.thumbnail], 6);
      await cache.close();
      cache = AttachmentCache(root, api);
      expect(await (await cache.original(room, photo)).readAsString(), 'abc');
      expect(await cache.thumbnail(room, video), [1, 2, 3]);
      expect(await cache.usage(), initial);
      expect(api.downloads, 3);
      expect(api.previews, 2);
      final other = Conversation.fromJson(summary(membership: 'next'));
      expect(await cache.lookup(other, photo), isNull);
      await cache.reconcile([other]);
      expect(await cache.usage(), initial);
      expect(await cache.lookup(other, photo), isNull);
    },
  );

  test(
    'system sharing requires a complete local original and never fetches it',
    () async {
      final preview = PreviewApi();
      final repo = ChatRepository(
        preview,
        me,
        Outbox(MemoryStore(), 'external-share'),
        cache: cache,
      );
      final t = repo.put(room)..merge([]);
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(paths, (_) async => root.path);
      final shared = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final data = call.arguments as Map;
        shared.add(data);
        for (final path in data['paths'] ?? []) {
          expect(await File(path).readAsString(), 'abc');
        }
        return 'ok';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(paths, null);
      });
      Future<bool> share(Attachment? file) => shareExternally(
        chat,
        t,
        Message(
          'id',
          room.id,
          '2',
          'c',
          file == null ? '正文' : '',
          DateTime.now(),
          1,
          file: file,
        ),
        origin: const Rect.fromLTWH(5, 5, 20, 20),
        active: () => true,
      );
      for (final file in [photo, video, document]) {
        if (file != document) await cache.thumbnail(room, file);
        final count = shared.length;
        final downloads = api.downloads;
        await expectLater(share(file), throwsA(isA<ChatError>()));
        expect(api.downloads, downloads);
        final original = await cache.original(room, file);
        await original.writeAsString('x');
        await expectLater(share(file), throwsA(isA<ChatError>()));
        expect(shared, hasLength(count));
        expect(api.downloads, downloads + 1);
        await original.writeAsString('abc');
        cache.localOnly = true;
        expect(await share(file), isTrue);
        expect(shared.last['text'] ?? '', isEmpty);
        expect(shared.last['mimeTypes'], [file.mediaType]);
        expect(
          p.basename(shared.last['paths'].single),
          LocalFiles.safeName(file.name),
        );
        expect(shared.last['paths'].single, isNot(original.path));
        expect(await original.readAsString(), 'abc');
        expect(api.downloads, downloads + 1);
        cache.localOnly = false;
      }
      await share(null);
      expect(shared.last['text'], '正文');
      expect(shared.last['paths'] ?? [], isEmpty);
      expect(shared.last['mimeTypes'] ?? [], isEmpty);
    },
  );

  test(
    'failed downloads are never published, corrupt files are redownloaded',
    () async {
      api.broken = true;
      await expectLater(
        cache.original(room, document),
        throwsA(isA<ChatError>()),
      );
      expect(await cache.lookup(room, document), isNull);
      expect(await cache.usage(), isEmpty);
      api.broken = false;
      final local = await cache.original(room, document);
      await local.writeAsString('a');
      expect(await cache.lookup(room, document), isNull);
      expect(
        await (await cache.original(room, document)).readAsString(),
        'abc',
      );
      expect(api.downloads, 3);
    },
  );

  test(
    'confirmed upload remains cached and isolated after membership change',
    () async {
      final source = await File('${root.path}/source').writeAsString('abc');
      final preview = PreviewApi();
      addTearDown(preview.close);
      final repo = ChatRepository(
        preview,
        me,
        Outbox(MemoryStore(), 'test'),
        cache: cache,
      );
      final t = repo.put(room)..merge([]);
      final pending = Outgoing(
        room.id,
        room.membership,
        'msg',
        '',
        DateTime.now(),
        file: PendingFile(
          source.path,
          document.name,
          3,
          'upload',
          fileId: document.id,
        ),
      );
      repo.outbox.items['msg'] = pending;
      t.pending.add(pending);
      expect(
        repo.accept(
          t,
          Message(
            'msg',
            room.id,
            me.id,
            'msg',
            '',
            DateTime.now(),
            1,
            file: document,
          ),
        ),
        isTrue,
      );
      expect(
        await (await cache.original(room, document)).readAsString(),
        'abc',
      );
      expect(api.downloads, 0);
      repo.put(Conversation.fromJson(summary(membership: 'next')));
      await expectLater(
        cache.original(room, document),
        throwsA(isA<ChatError>()),
      );
      await cache.reconcile(repo.rooms.values.map((t) => t.room));
      expect((await cache.usage()).keys, contains(CacheKind.file));
      expect(cache.messages.read(room, 1, 1).keys, [1]);
      expect(await cache.lookup(repo.rooms['1']!.room, document), isNull);
      expect(await source.exists(), isTrue);
    },
  );

  test('membership loss cancels queued and running transfers and prevents later writes', () async {
    api.started = Completer();
    final first = cache.warm(room, photo);
    await api.started!.future;
    final second = cache.warm(room, document);
    await cache.remove(room);
    await Future.wait([first, second]);
    expect(api.downloads, 1);
    expect((await cache.usage()).keys, isNot(contains(CacheKind.image)));
  });

  test(
    'network failure opens the app and a 401 clears only the credential',
    () async {
      final store = MemoryStore();
      await store.write(
        'trchat.session',
        jsonEncode({
          'user': me.id,
          'queue': 'q',
          'token': 'test',
          'server': 'https://example.invalid',
        }),
      );
      await cache.warm(room, document);
      var status = 0;
      final session = SessionController(
        store,
        createApi: (uri, [token]) => _Unavailable(status),
        cacheDirectory: (_) async => root,
      );
      addTearDown(session.dispose);
      await session.restore();
      await Future<void>.delayed(Duration.zero);
      expect(session.chat!.offline, isTrue);
      expect(session.chat!.repo.rooms, isEmpty);
      expect(await cache.lookup(room, document), isNotNull);
      status = 401;
      final next = SessionController(
        store,
        createApi: (uri, [token]) => _Unavailable(status),
        cacheDirectory: (_) async => root,
      );
      addTearDown(next.dispose);
      session.chat!.stop();
      await next.restore();
      await Future<void>.delayed(Duration.zero);
      expect(next.chat, isNull);
      expect(store.values.containsKey('trchat.session'), isFalse);
      expect(await cache.lookup(room, document), isNotNull);
    },
  );

  test(
    'clear selected categories, read legacy entries and refill on demand',
    () async {
      final outside = await File('${root.path}/source')
          .writeAsString('original');
      await cache.warm(room, photo);
      await cache.warm(room, video);
      await cache.warm(room, document);
      final path = (await cache.lookup(room, photo))!.parent.path;
      final metadata = File('$path/info.json');
      await metadata.writeAsString(jsonEncode({'file': photo.toJson()}));
      final before = await cache.usage();
      expect(before[CacheKind.image], 3 + await metadata.length());
      await cache.clear({CacheKind.image, CacheKind.file});
      expect(await cache.lookup(room, photo), isNull);
      expect(await cache.lookup(room, document), isNull);
      expect(await cache.usage(), {
        CacheKind.video: before[CacheKind.video],
        CacheKind.thumbnail: 6,
      });
      await cache.clear({CacheKind.thumbnail});
      expect(await cache.lookup(room, video), isNotNull);
      expect(await cache.lookup(room, video, thumb: true), isNull);
      await cache.warm(room, photo);
      expect(api.downloads, 4);
      expect(api.previews, 3);
      await cache.clear(CacheKind.values.toSet());
      expect(await cache.usage(), isEmpty);
      expect(await outside.readAsString(), 'original');
      await cache.warm(room, document);
      expect(await cache.lookup(room, document), isNotNull);
    },
  );

  test('clearing cancels only selected pending and active downloads', () async {
    api.started = Completer();
    final first = cache.warm(room, photo);
    await api.started!.future;
    final second = cache.warm(
      room,
      const Attachment('z', 'two.jpg', 3, 'image/jpeg'),
    );
    final third = cache.warm(room, document);
    api.started = null;
    await cache.clear({CacheKind.image});
    await Future.wait([first, second, third]);
    expect(api.downloads, 2);
    expect(await cache.lookup(room, photo), isNull);
    expect(await cache.lookup(room, document), isNotNull);
    final firstThumb = await cache.lookup(room, photo, thumb: true);
    final secondThumb = await cache.lookup(
      room,
      const Attachment('z', 'two.jpg', 3, 'image/jpeg'),
      thumb: true,
    );
    expect(firstThumb, isNotNull);
    expect(secondThumb!.path, isNot(firstThumb!.path));
    expect((await cache.usage())[CacheKind.thumbnail], 6);
  });
}
