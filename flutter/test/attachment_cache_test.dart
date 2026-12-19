import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

class _Remote extends PreviewFiles {
  final originals = <String>[], previews = <String>[];
  final started = Completer<void>();
  Completer<void>? hold;
  String content = 'abc';

  @override
  Future<Uint8List> thumbnail(String id, CancelToken cancel) async {
    previews.add(id);
    return Uint8List.fromList([1, 2]);
  }

  @override
  Future<String?> download(
    Attachment file,
    File target,
    CancelToken token,
    void Function(double) progress,
  ) async {
    originals.add(file.id);
    if (!started.isCompleted) started.complete();
    if (originals.length == 1 && hold != null) {
      await Future.any([token.whenCancel, hold!.future]);
    }
    if (token.isCancelled) throw const ChatError('取消', 499);
    await target.writeAsString(content);
    progress(1);
    return file.contentHash == null ? null : _digest(content);
  }
}

void main() {
  final group = Conversation.fromJson(summary());
  final direct = Conversation.fromJson({
    ...summary(membership: 'second'),
    'conversationId': '2',
    'kind': 'direct',
  });
  Attachment image(
    String id, {
    String? source = 'server',
    String? hash,
    String name = 'a.jpg',
    bool invalid = false,
  }) => Attachment(
    id,
    name,
    3,
    'image/jpeg',
    sha256Source: source,
    sha256: source == null ? null : hash ?? _digest('abc'),
    isInvalid: invalid,
  );
  final a = image('a'), b = image('b', name: 'renamed.jpeg');
  late Directory root;
  late AttachmentCache cache;
  late _Remote api;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-attachment-cache-');
    api = _Remote();
    cache = AttachmentCache(root, api);
  });
  tearDown(() async {
    await cache.close();
    await root.delete(recursive: true);
  });

  test(
    'trusted group and direct files share downloads, disk and offline lookups',
    () async {
      api.hold = Completer();
      final first = cache.original(group, a);
      await api.started.future;
      final next = cache.original(direct, b);
      await Future.wait([
        cache.thumbnail(group, a),
        cache.thumbnail(direct, b),
      ]);
      expect(cache.downloads.active, hasLength(1));
      api.hold!.complete();
      final path = (await first).path;
      expect((await next).path, path);
      expect(api.originals, ['a']);
      expect(api.previews, hasLength(1));
      final sizes = await cache.usage();
      expect(sizes[CacheKind.thumbnail], 2);
      await cache.remove(group);
      await expectLater(cache.lookup(group, a), throwsA(isA<ChatError>()));
      expect((await cache.original(direct, b)).path, path);
      await cache.close();
      cache = AttachmentCache(root, api)..localOnly = true;
      final old = direct.asReadOnly();
      expect((await cache.original(old, image('c', invalid: true))).path, path);
      expect(await cache.thumbnail(old, b), [1, 2]);
      expect(await cache.usage(), sizes);
      final other = AttachmentCache(Directory(p.join(root.path, 'other')), api);
      expect(await other.lookup(direct, b), isNull);
      await other.close();
      await cache.clear({CacheKind.image});
      expect(await cache.lookup(group, a), isNull);
      expect(await cache.lookup(direct, b), isNull);
      expect(await cache.thumbnail(direct, b), [1, 2]);
      await cache.clear({CacheKind.thumbnail});
      expect(await cache.usage(), isEmpty);
      expect(await cache.lookup(group, a, thumb: true), isNull);
    },
  );

  test('client hashes hit across groups without a new download or a forwarding record', () async {
    final source = image('source', source: 'client');
    final destination = Conversation.fromJson({
      ...summary(membership: 'third'),
      'conversationId': '3',
    });
    final forwarded = Attachment.fromJson({
      ...source.toJson(),
      'fileId': 'forwarded',
    });
    final full = await cache.original(group, source);
    await cache.thumbnail(group, source);
    await cache.close();
    cache = AttachmentCache(root, api);
    expect((await cache.lookup(destination, forwarded))?.path, full.path);
    expect((await cache.original(destination, forwarded)).path, full.path);
    expect(await cache.thumbnail(destination, forwarded), [1, 2]);
    expect(cache.downloads.isEmpty, isTrue);
    expect(api.originals, ['source']);
    expect(api.previews, ['source']);
    cache.localOnly = true;
    final noSource = Attachment.fromJson({
      ...source.toJson()..remove('sha256Source'),
      'fileId': 'another',
    });
    expect((await cache.original(direct, noSource)).path, full.path);
    expect((await cache.original(direct, b)).path, full.path);
    expect(await cache.lookup(direct, image('fake', hash: '../fake')), isNull);
    expect(await cache.lookup(direct, image('missing', source: null)), isNull);
  });

  test(
    'direct uploads share a pending transfer across different file IDs',
    () async {
      api.hold = Completer();
      final first = cache.original(group, image('source', source: 'client'));
      await api.started.future;
      final second = cache.original(direct, image('forward', source: 'client'));
      final third = cache.original(direct, b);
      await cache.thumbnail(direct, b);
      expect(cache.downloads.active, hasLength(1));
      expect(cache.downloads.waiting, isEmpty);
      api.hold!.complete();
      final files = await Future.wait([first, second, third]);
      expect(files.map((f) => f.path).toSet(), hasLength(1));
      expect(api.originals, ['source']);
    },
  );

  test('wrong bytes cannot be published under a claimed client hash', () async {
    api.content = 'xyz';
    final forged = image('forged', source: 'client');
    await expectLater(
      cache.original(direct, forged),
      throwsA(isA<ChatError>()),
    );
    expect(await cache.lookup(group, a), isNull);
    api.content = 'abc';
    expect(await (await cache.original(direct, b)).readAsString(), 'abc');
  });

  test(
    'new metadata for an active file does not open a second partial writer',
    () async {
      api.hold = Completer();
      final first = cache.original(group, image('a', source: null));
      await api.started.future;
      final updated = cache.original(group, a);
      await cache.thumbnail(group, a);
      api.hold!.complete();
      expect((await first).path, (await updated).path);
      expect(api.originals, ['a']);
    },
  );

  test('legacy downloads only use their own file ID', () async {
    final first = image('1', source: 'client'),
        second = image('2', source: null);
    final files = await Future.wait([
      cache.original(group, first),
      cache.original(direct, second),
    ]);
    expect(files.first.path, isNot(files.last.path));
    expect((await cache.original(direct, second)).path, files.last.path);
    expect((await cache.original(direct, b)).path, files.first.path);
    expect(api.originals, hasLength(2));
  });

  test('a corrupt original cannot prime shared storage', () async {
    api.content = 'xyz';
    await expectLater(cache.original(group, a), throwsA(isA<ChatError>()));
    expect(await cache.lookup(direct, b), isNull);
    expect(await cache.usage(), isEmpty);
    api.content = 'abc';
    expect(await (await cache.original(direct, b)).readAsString(), 'abc');
    expect(api.originals, ['a', 'b']);
  });

  test(
    'previews use the message hash even before downloading originals',
    () async {
      final upload = image('first', source: 'client');
      await cache.thumbnail(group, upload);
      expect(await cache.lookup(direct, b, thumb: true), isNotNull);
      expect(await cache.lookup(direct, b), isNull);
      expect(api.originals, isEmpty);
      await cache.original(group, upload);
      expect(await cache.thumbnail(direct, b), [1, 2]);
      final second = image('second', source: 'client');
      await cache.original(direct, second);
      expect(await cache.thumbnail(direct, second), [1, 2]);
      expect(api.previews, ['first']);
      expect(api.originals, ['first']);
      expect((await cache.usage())[CacheKind.thumbnail], 2);
    },
  );

  test('a locally sent large video is reusable as a different file ID after restart', () async {
    final bytes = 'video' * 65536;
    final source = await File(p.join(root.path, 'sent.mp4'))
        .writeAsString(bytes);
    final hash = _digest(bytes);
    final sent = Attachment(
      '11',
      'sent.mp4',
      bytes.length,
      'video/mp4',
      sha256: hash,
      sha256Source: 'client',
    );
    final forwarded = Attachment(
      '22',
      'copy.mp4',
      bytes.length,
      'video/mp4',
      sha256: hash,
      sha256Source: 'server',
    );
    await cache.warm(
      group,
      sent,
      source: source,
      preview: Uint8List.fromList([4, 5]),
    );
    await cache.close();
    cache = AttachmentCache(root, api)..localOnly = true;
    expect(
      await (await cache.original(direct, forwarded)).readAsString(),
      bytes,
    );
    expect(await cache.thumbnail(direct, forwarded), [4, 5]);
    expect(api.originals, isEmpty);
    expect(api.previews, isEmpty);
    await cache.clear(CacheKind.values.toSet());
    expect(await cache.lookup(group, sent), isNull);
    expect(await cache.lookup(direct, forwarded), isNull);
    expect(await source.exists(), isTrue);
  });

  test(
    'a shared viewer retries with its own file after the owner leaves',
    () async {
      api.hold = Completer();
      final first = cache.original(group, a);
      final failed = expectLater(first, throwsA(isA<ChatError>()));
      await api.started.future;
      final second = cache.original(direct, b);
      await cache.remove(group);
      await failed;
      expect(await (await second).readAsString(), 'abc');
      expect(api.originals, ['a', 'b']);
    },
  );

  test('old files stay local by ID until a message supplies a hash', () async {
    final path = p.join(
      root.path,
      _digest(jsonEncode([group.id, group.membership])).substring(0, 32),
      _digest('a').substring(0, 32),
    );
    await Directory(path).create(recursive: true);
    final legacy = await File(p.join(path, 'original.jpg'))
        .writeAsString('abc');
    await File(p.join(path, 'info.json'))
        .writeAsString('{"mediaType":"image/jpeg"}');
    cache.localOnly = true;
    expect(
      (await cache.original(group, image('a', source: null))).path,
      legacy.path,
    );
    expect(await cache.lookup(direct, b), isNull);
    expect(
      await File(p.join(root.path, 'attachments.sqlite')).exists(),
      isFalse,
    );
    expect((await cache.original(group, a)).path, legacy.path);
    expect((await cache.original(direct, b)).path, legacy.path);
    expect(await legacy.exists(), isTrue);
    expect(api.originals, isEmpty);
  });

  test('message cache enriches old rows when the hash arrives at the same change sequence', () {
    Message message(Attachment file) =>
        Message('1', group.id, '1', '1', '', DateTime.utc(2026), 1, file: file);
    cache.messages.put(group, [message(image('a', source: null))]);
    cache.messages.put(group, [message(a)]);
    cache.messages.put(group, [message(image('a', source: null))]);
    final file = cache.messages.read(group, 1, 1)[1]!.file!;
    expect(file.sha256, a.sha256);
    expect(file.sha256Source, 'server');
  });
}
