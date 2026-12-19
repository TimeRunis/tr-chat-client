import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/features/conversations/cache_optimization_dialog.dart';

import 'support/fixtures.dart';

class _Api extends PreviewApi {
  final requests = <(String, int?, int?)>[];
  int? failBefore;
  void Function()? onHistory;

  @override
  Future<({List<Message> items, bool more})> history(
    String id, {
    int? before,
    int? after,
    int? limit,
  }) async {
    requests.add((id, before, limit));
    if (failBefore == before) throw const ChatError('offline');
    onHistory?.call();
    return super.history(id, before: before, after: after, limit: limit);
  }
}

final hash = sha256.convert('abc'.codeUnits).toString();

Message _message(
  int i, {
  String room = '1',
  bool hashed = false,
  String? fileId,
}) => Message(
  'm-$room-$i',
  room,
  '2',
  'c-$i',
  '本地内容',
  DateTime.utc(2026),
  i,
  file: Attachment(
    fileId ?? 'file-$room-$i',
    'a.jpg',
    3,
    'image/jpeg',
    sha256: hashed ? hash : null,
    sha256Source: hashed ? 'client' : null,
  ),
);

void main() {
  late Directory root;
  late _Api api;
  late ChatRepository repo;
  late AttachmentCache cache;
  void open() {
    cache = AttachmentCache(root, api.files);
    repo = ChatRepository(api, me, Outbox(MemoryStore(), 'test'), cache: cache);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-cache-upgrade-');
    api = _Api();
    open();
  });
  tearDown(() async {
    await cache.close();
    api.close();
    await root.delete(recursive: true);
  });

  Conversation seed({String id = '1', int latest = 10}) {
    final data = summary(
      id: id,
      membership: 'member-$id',
      latest: latest,
      unread: 2,
    );
    api.rows.add(data);
    final room = Conversation.fromJson(data);
    cache.workspace.saveRoom(room);
    return room;
  }

  Future<void> start() async {
    repo.restore();
    await repo.optimization.prepare();
    await repo.refresh();
  }

  Future<File> warm(
    Conversation room,
    Message m, {
    String content = 'abc',
    int preview = 1,
  }) async {
    final source = await File(p.join(root.path, 'incoming'))
        .writeAsString(content);
    await cache.warm(
      room,
      m.file!,
      source: source,
      preview: Uint8List.fromList([preview, 2]),
    );
    return (await cache.lookup(room, m.file!))!;
  }

  test(
    'fresh and text-only accounts never see the upgrade after later sync',
    () async {
      await start();
      expect(repo.optimization.pending, isFalse);
      final room = seed();
      cache.messages.put(room, [_message(3)]);
      await cache.close();
      open();
      await start();
      expect(repo.optimization.pending, isFalse);
      expect(api.requests, isEmpty);
      await cache.close();
      await root.delete(recursive: true);
      root = await Directory.systemTemp.createTemp('tr-cache-other-account-');
      open();
      final other = seed(id: '2');
      cache.messages.put(other, [
        Message('m', '2', '2', 'c', 'text', DateTime.utc(2026), 1),
      ]);
      await start();
      expect(repo.optimization.pending, isFalse);
    },
  );

  test('refreshes just the cached rows without changing unread, history or local text', () async {
    final room = seed();
    cache.messages.put(room, [
      _message(1),
      _message(4),
      _message(5),
      _message(7, hashed: true),
    ]);
    cache.workspace.indexFiles(room, [
      for (final n in [1, 3, 4, 7]) GroupFile.fromMessage(_message(n), '本地昵称'),
    ]);
    api.messages['1'] = [
      Message.fromJson({
        ..._message(1, hashed: true).toJson(),
        'text': 'remote',
      }),
      _message(2, hashed: true),
      _message(3, hashed: true),
      _message(4),
      _message(5, hashed: true, fileId: 'replacement'),
      _message(6, hashed: true),
    ];
    final path = await warm(room, _message(1));
    await start();
    final t = repo.rooms['1']!;
    repo.localHistory(t);
    final task = repo.optimization;
    expect(task.pending, isTrue);
    expect(api.requests, isEmpty);
    await task.run();
    expect(api.requests, [('1', 6, 5)]);
    expect(task.pending, isFalse);
    expect(task.updated, 3);
    expect(task.missing, 1);
    expect(task.skipped, 1);
    expect(task.copies, 0);
    expect(t.room.unread, 2);
    expect(t.room.read, 8);
    expect(t.knownAt(1)?.file?.contentHash, hash);
    final rows = cache.messages.read(room, 1, 10);
    expect(rows.keys, unorderedEquals([1, 4, 5, 7]));
    expect(rows[1]!.file!.sha256Source, 'client');
    expect(rows[1]!.text, '本地内容');
    expect(rows[4]!.file!.contentHash, isNull);
    expect(rows[5]!.file!.contentHash, isNull);
    final files = cache.workspace.files(room, FileCategory.all, null);
    expect(files.map((f) => f.seq), [7, 4, 3, 1]);
    expect(files.map((f) => f.file.contentHash), [hash, null, hash, hash]);
    expect(files.last.senderName, '本地昵称');
    expect(cache.downloads.active, isEmpty);
    await cache.close();
    open();
    await start();
    expect(repo.optimization.pending, isFalse);
    expect(api.requests, hasLength(1));
    cache.localOnly = true;
    final forward = _message(2, room: '2', hashed: true).file!;
    final other = Conversation.fromJson(summary(id: '2'));
    expect((await cache.original(other, forward)).path, path.path);
    expect(await cache.thumbnail(other, forward), [1, 2]);
  });

  test('physical-only upgrade removes verified copies, maintaining legacy offline reads', () async {
    final a = seed(), b = seed(id: '2');
    final first = _message(1),
        second = _message(2, room: '2'),
        other = _message(3);
    final x = await warm(a, first);
    final y = await warm(b, second);
    final z = await warm(a, other, content: 'def', preview: 3);
    final part = await File('${x.path}.part').writeAsString('abc');
    final original = File(p.join(root.path, 'incoming'));
    await start();
    final task = repo.optimization;
    expect(task.pending, isTrue);
    expect(x.existsSync() && y.existsSync(), isTrue);
    await task.run();
    expect(task.copies, 2);
    expect(task.bytes, 5);
    expect(task.updated, 0);
    expect(api.requests, isEmpty);
    expect(x.existsSync(), isNot(y.existsSync()));
    expect(z.existsSync(), isTrue);
    expect(part.readAsStringSync(), 'abc');
    expect(original.readAsStringSync(), 'def');
    await cache.close();
    open();
    await start();
    cache.localOnly = true;
    expect(repo.optimization.pending, isFalse);
    final kept = await cache.original(a, first.file!);
    expect(kept.readAsStringSync(), 'abc');
    expect((await cache.original(b, second.file!)).path, kept.path);
    expect(await cache.thumbnail(a, first.file!), [1, 2]);
    expect(await cache.thumbnail(b, second.file!), [1, 2]);
    expect(await cache.thumbnail(a, other.file!), [3, 2]);
    expect((await cache.original(a, other.file!)).readAsStringSync(), 'def');
    await cache.clear({CacheKind.thumbnail});
    expect(await cache.lookup(b, second.file!, thumb: true), isNull);
    expect(await cache.lookup(b, second.file!), isNotNull);
    await cache.clear({CacheKind.image});
    expect(await cache.lookup(b, second.file!), isNull);
  });

  test('dedup redirects existing content references and preserves no-hash messages', () async {
    final a = seed(), b = seed(id: '2');
    final first = _message(1), second = _message(2, room: '2');
    cache.messages.put(a, [first]);
    cache.messages.put(b, [second]);
    await warm(a, first);
    await warm(b, second);
    api.messages['1'] = [_message(1, hashed: true)];
    api.messages['2'] = [second];
    await start();
    final task = repo.optimization;
    await task.run();
    expect((task.updated, task.missing, task.copies, task.bytes), (1, 1, 2, 5));
    await cache.close();
    open();
    await start();
    cache.localOnly = true;
    expect(cache.messages.read(b, 2, 2)[2]!.file!.contentHash, isNull);
    final fromA = cache.messages.read(a, 1, 1)[1]!.file!;
    final shared = await cache.original(a, fromA);
    expect((await cache.original(b, second.file!)).path, shared.path);
    expect((await cache.original(a, first.file!)).path, shared.path);
    expect(await cache.thumbnail(a, fromA), [1, 2]);
    expect(await cache.thumbnail(b, second.file!), [1, 2]);
    expect(api.requests, hasLength(2));
  });

  test('after interruption resumes at the first unfinished range without rechecking legacy rows', () async {
    final room = seed(latest: 210);
    cache.messages.put(room, [
      _message(1),
      _message(104),
      _message(205),
      _message(206),
    ]);
    api.messages['1'] = [
      _message(1, hashed: true),
      _message(104, hashed: true),
      _message(205),
      _message(206, hashed: true),
    ];
    api.failBefore = 105;
    await start();
    await expectLater(repo.optimization.run(), throwsA(isA<ChatError>()));
    await cache.close();
    open();
    api.failBefore = null;
    await start();
    final task = repo.optimization;
    expect(task.started, isTrue);
    expect(task.missing, 1);
    expect(task.updated, 1);
    await task.run();
    expect(api.requests, [
      ('1', 207, 2),
      ('1', 105, 1),
      ('1', 105, 1),
      ('1', 2, 1),
    ]);
    expect((task.updated, task.missing), (3, 1));
    expect(task.pending, isFalse);
  });

  test('skip is permanent, and never removes a duplicate', () async {
    final room = seed();
    final x = await warm(room, _message(1)), y = await warm(room, _message(2));
    await start();
    repo.optimization.finish();
    await cache.close();
    open();
    await start();
    expect(repo.optimization.pending, isFalse);
    expect(x.existsSync() && y.existsSync(), isTrue);
    expect(api.requests, isEmpty);
  });

  test(
    'changed membership while awaiting a response cannot patch a replacement',
    () async {
      final room = seed();
      cache.messages.put(room, [_message(1)]);
      api.messages['1'] = [_message(1, hashed: true)];
      await start();
      api.onHistory = () =>
          repo.put(Conversation.fromJson(summary(membership: 'new')));
      await repo.optimization.run();
      expect(cache.messages.read(room, 1, 1)[1]?.file?.contentHash, isNull);
      expect(repo.optimization.updated, 0);
    },
  );
  test(
    'large mixed pages only patch existing rows up to the upgrade boundary',
    () async {
      final room = seed(latest: 220);
      cache.messages.put(room, [
        for (var i = 1; i <= 200; i++)
          if (i % 3 != 0) _message(i),
      ]);
      cache.workspace.indexFiles(room, [
        for (var i = 1; i <= 200; i++)
          if (i % 2 == 1 || i % 3 == 0)
            GroupFile.fromMessage(_message(i), 'sender'),
      ]);
      api.messages['1'] = [
        for (var i = 1; i <= 220; i++) _message(i, hashed: true),
      ];
      await start();
      cache.messages.put(room, [_message(201)]);
      await repo.optimization.run();
      final rows = cache.messages.read(room, 1, 220);
      expect(repo.optimization.updated, 200);
      expect(rows.length, 135);
      expect(rows[201]!.file!.contentHash, isNull);
      expect(rows[3], isNull);
      expect(rows[1]!.file!.contentHash, hash);
      expect(api.requests.map((r) => r.$3).fold(0, (a, b) => a + b!), 200);
      expect(api.requests.every((r) => r.$3! <= 100), isTrue);
    },
  );

  test(
    'deleting history in flight does not restore a cleared message',
    () async {
      final room = seed();
      cache.messages.put(room, [_message(1)]);
      api.messages['1'] = [_message(1, hashed: true)];
      await start();
      api.onHistory = cache.messages.clear;
      await expectLater(repo.optimization.run(), throwsA(isA<ChatError>()));
      expect(cache.messages.read(room, 1, 1), isEmpty);
      expect(repo.optimization.updated, 0);
    },
  );

  test('failed index writes never remove physical copies', () async {
    final room = seed();
    final x = await warm(room, _message(1)), y = await warm(room, _message(2));
    await start();
    await Directory(p.join(root.path, 'attachments.sqlite')).create();
    await repo.optimization.run();
    expect(repo.optimization.copies, 0);
    expect(repo.optimization.skipped, 2);
    expect(x.readAsStringSync(), 'abc');
    expect(y.readAsStringSync(), 'abc');
  });

  testWidgets('result shows only real savings and distinguishes older files', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final room = seed();
      cache.messages.put(room, [_message(1), _message(2)]);
      await warm(room, _message(1));
      await warm(room, _message(2));
      api.messages['1'] = [_message(1, hashed: true), _message(2)];
      await start();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCacheOptimization(context, repo.optimization),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('优化缓存'), findsOneWidget);
    expect(api.requests, isEmpty);
    await tester.runAsync(() async {
      await tester.tap(find.text('开始优化'));
      for (var i = 0; i < 200 && repo.optimization.running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('缓存优化完成'), findsOneWidget);
    expect(find.text('已补全附件信息'), findsOneWidget);
    expect(find.text('2 份'), findsOneWidget);
    expect(find.text('5 B'), findsOneWidget);
    expect(find.text('服务端仍缺少哈希'), findsOneWidget);
    expect(find.text('1 条'), findsNWidgets(2));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('缓存优化完成'), findsNothing);
  });
}
