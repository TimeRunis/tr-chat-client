import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

class _History extends PreviewApi {
  final requests = <(int?, int?, int?)>[];
  Completer<void>? waiting;
  bool offline = false;

  @override
  Future<({List<Message> items, bool more})> history(
    String id, {
    int? before,
    int? after,
    int? limit,
  }) async {
    requests.add((before, after, limit));
    if (offline) throw const ChatError('offline');
    if (waiting != null) await waiting!.future;
    return super.history(id, before: before, after: after, limit: limit);
  }
}

Message message(int i) => Message(
  'id-$i',
  '1',
  '2',
  'client-$i',
  '第 $i 条',
  DateTime.utc(2026, 1, 1, 0, 0, i),
  i,
);

Conversation room(
  int n, {
  int floor = 1,
  String member = 'a',
  bool last = false,
}) => Conversation.fromJson({
  ...summary(latest: n, membership: member, last: last ? message(n) : null),
  'visibleFromSeq': '$floor',
});

void main() {
  late Directory root;
  late _History api;
  late ChatRepository repo;
  late AttachmentCache cache;
  void open() {
    cache = AttachmentCache(root, api.files);
    repo = ChatRepository(api, me, Outbox(MemoryStore(), 'test'), cache: cache);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-history-');
    api = _History();
    api.messages['1'] = [for (int i = 1; i <= 300; i++) message(i)];
    open();
  });
  tearDown(() async {
    await cache.close();
    api.close();
    await root.delete(recursive: true);
  });

  test(
    'restart and older pages avoid all history requests when cached',
    () async {
      api.rows.add(summary(latest: 67, last: message(67)));
      await repo.refresh();
      final t = repo.rooms['1']!;
      await repo.history(t);
      expect(t.messages.first.seq, 38);
      expect(t.hasOlder, isTrue);
      await repo.history(t, older: true);
      await repo.history(t, older: true);
      expect(t.messages.length, 67);
      expect(t.hasOlder, isFalse);
      expect(api.requests, [(67, null, 29), (38, null, 30), (8, null, 7)]);
      expect((await cache.usage())[CacheKind.messages], greaterThan(0));
      await cache.close();
      open();
      api.requests.clear();
      api.offline = true;
      await repo.refresh();
      final next = repo.rooms['1']!;
      await repo.history(next);
      await repo.history(next, older: true);
      await repo.history(next, older: true);
      await repo.history(next);
      expect(api.requests, isEmpty);
      expect(
        next.messages.map((m) => m.toJson()),
        t.messages.map((m) => m.toJson()),
      );
    },
  );

  test(
    'locating a distant seq reads one window and pages in either direction',
    () async {
      final t = repo.put(room(100000, last: true));
      t.merge([
        for (var i = 99971; i <= 100000; i++) message(i),
      ], moreBefore: true);
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      expect(await chat.locate(t, 'id-90', 90, current: () => true), isTrue);
      expect(api.requests, [(106, null, 31)]);
      expect(t.displayedOldest, 75);
      expect(t.windowEnd, 105);
      expect(t.synced, 100000);
      expect(t.oldest, 99971);
      repo.accept(t, message(100001));
      expect(t.synced, 100001);
      expect(t.messages.last.seq, 105);
      await chat.load(t, newer: true);
      await chat.load(t, older: true);
      expect(api.requests, [(106, null, 31), (null, 105, 30), (75, null, 30)]);
      expect(t.messages.map((m) => m.seq), [for (int i = 45; i <= 135; i++) i]);
      t.showLatest();
      expect(t.messages.first.seq, 99971);
      expect(t.messages.last.seq, 100001);
      api.requests.clear();
      api.offline = true;
      expect(await chat.locate(t, 'id-90', 90, current: () => true), isTrue);
      expect(t.messages.length, 31);
      expect(api.requests, isEmpty);
    },
  );

  test('an isolated cached target is usable immediately and joins the live tail without duplicates', () async {
    final t = repo.put(room(100));
    t.merge([for (int i = 71; i <= 100; i++) message(i)], moreBefore: true);
    cache.messages.put(t.room, [message(40), message(60)]);
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    expect(await chat.locate(t, 'id-40', 40, current: () => true), isTrue);
    expect(t.messages.single.seq, 40);
    expect(api.requests, isEmpty);
    await chat.load(t, newer: true);
    expect(api.requests, [(null, 40, 19), (null, 60, 10)]);
    expect(t.hasNewer, isFalse);
    expect(t.messages.map((m) => m.seq), [for (int i = 40; i <= 100; i++) i]);
    expect(t.synced, 100);
    expect(t.hasOlder, isTrue);
  });

  test(
    'stale, hidden and recalled targets never replace the displayed history',
    () async {
      final t = repo.put(room(300, floor: 40));
      await repo.history(t);
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      api.requests.clear();
      expect(await chat.locate(t, 'id-39', 39, current: () => true), isFalse);
      expect(await chat.locate(t, 'wrong', 299, current: () => true), isFalse);
      expect(api.requests, isEmpty);
      api.waiting = Completer<void>();
      var current = true;
      final pending = chat.locate(t, 'id-80', 80, current: () => current);
      current = false;
      api.waiting!.complete();
      expect(await pending, isFalse);
      expect(t.hasNewer, isFalse);
      t.applyVersion(
        Message(
          'id-80',
          '1',
          '2',
          'client-80',
          '',
          DateTime.now(),
          80,
          changeSeq: 1,
          recalledBy: '2',
        ),
      );
      expect(await chat.locate(t, 'id-80', 80, current: () => true), isFalse);
      expect(t.hasNewer, isFalse);
      expect(t.messages.first.seq, 271);
    },
  );

  test('sparse cache and buffered pushes only request exact gaps', () async {
    final t = repo.put(room(12, last: true));
    cache.messages.put(t.room, [
      for (final i in [1, 2, 5, 6, 7, 9, 10]) message(i),
    ]);
    repo.accept(t, message(8));
    await repo.history(t);
    expect(api.requests, [(null, 2, 2), (null, 10, 1)]);
    expect(t.messages.map((m) => m.seq), [for (int i = 1; i <= 12; i++) i]);
    expect(t.buffered, isEmpty);
    api.requests.clear();
    repo.accept(t, message(16));
    repo.accept(t, message(14));
    repo.accept(t, message(14));
    expect(t.synced, 12);
    await repo.history(t);
    expect(api.requests, [(null, 12, 1), (null, 14, 1)]);
    expect(t.synced, 16);
    expect(t.messages.length, 16);
    expect(t.buffered, isEmpty);
    expect(cache.messages.read(t.room, 1, 16).length, 16);
  });

  test('first screen shows cached messages during a failed catch-up and retries only the gap', () async {
    final t = repo.put(room(14, last: true));
    cache.messages.put(t.room, [for (int i = 1; i <= 10; i++) message(i)]);
    api.offline = true;
    var rendered = 0;
    await expectLater(
      repo.history(t, onCached: () => rendered = t.synced),
      throwsA(isA<ChatError>()),
    );
    expect(rendered, 10);
    expect(t.synced, 10);
    api.offline = false;
    await repo.history(t);
    expect(t.synced, 14);
    expect(api.requests, [(null, 10, 3), (null, 10, 3)]);
  });

  test(
    'forward catch-up is bounded and excludes the summary and cached middle',
    () async {
      final t = repo.put(room(1))..merge([message(1)]);
      cache.messages.put(t.room, [message(103)]);
      repo.put(room(207, last: true));
      await repo.history(t);
      expect(api.requests, [
        (null, 1, 100),
        (null, 101, 1),
        (null, 103, 98),
        (null, 201, 5),
      ]);
      expect(t.synced, 207);
      expect(t.messages.length, 207);
    },
  );

  test(
    'membership changes suppress late pages and enforce the visibility floor',
    () async {
      final old = repo.put(room(8));
      cache.messages.put(old.room, [message(1)]);
      api.waiting = Completer();
      final loading = repo.history(old);
      await Future<void>.delayed(Duration.zero);
      expect(api.requests, isNotEmpty);
      final next = repo.put(room(8, member: 'next', floor: 6));
      api.waiting!.complete();
      await loading;
      expect(cache.messages.read(old.room, 1, 8).keys, [1]);
      expect(cache.workspace.headers().single['membershipId'], 'next');
      api.requests.clear();
      await repo.history(next);
      expect(api.requests, [(9, null, 3)]);
      expect(next.messages.map((m) => m.seq), [6, 7, 8]);
      expect(next.hasOlder, isFalse);
      await repo.forget(next.room.id, next.room.membership);
      expect(cache.messages.read(next.room, 1, 8).keys, [6, 7, 8]);
      expect(cache.workspace.headers(), isEmpty);
      await cache.close();
      open();
      repo.restore();
      expect(repo.rooms, isEmpty);
      expect(cache.messages.read(old.room, 1, 8).keys, [1]);
    },
  );

  test('a delayed page cannot repopulate manually cleared messages', () async {
    final t = repo.put(room(4));
    cache.messages.put(t.room, [message(1)]);
    api.waiting = Completer();
    final loading = repo.history(t);
    await Future<void>.delayed(Duration.zero);
    await cache.clear({CacheKind.messages});
    api.waiting!.complete();
    await loading;
    expect(t.messages.length, 4);
    expect(await cache.usage(), isEmpty);
    repo.accept(t, message(5));
    expect(cache.messages.read(t.room, 1, 5).keys, [5]);
    await cache.clear({
      CacheKind.image,
      CacheKind.file,
      CacheKind.thumbnail,
      CacheKind.video,
    });
    expect(cache.messages.read(t.room, 1, 5).keys, [5]);
  });
}
