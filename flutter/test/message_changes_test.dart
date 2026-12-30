import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/message_cache.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';

import 'support/fixtures.dart';

Message version(
  int seq,
  int change, {
  String sender = '2',
  bool recall = false,
  Attachment? file,
}) => Message(
  '$seq',
  '1',
  sender,
  'client-$seq',
  recall || file != null ? '' : '消息$seq 第$change版',
  DateTime.utc(2026, 10, 1, 0, seq),
  seq,
  changeSeq: change,
  editedAt: !recall && change > 0 ? DateTime.utc(2026, 10, 2) : null,
  recalledAt: recall ? DateTime.utc(2026, 10, 3) : null,
  recalledBy: recall ? sender : null,
  file: file,
);

class _Changes extends PreviewApi {
  final requests = <int>[];
  bool failSecond = true;
  Completer<void>? hold;
  @override
  Future<({List<Message> items, int? next})> changes(
    String id,
    int after,
  ) async {
    requests.add(after);
    if (hold != null) await hold!.future;
    if (after == 0) return (items: [version(1, 4)], next: 4);
    if (failSecond) throw const ChatError('interrupted');
    return (items: [version(2, 12, recall: true)], next: null);
  }
}

void main() {
  test(
    'reply previews preserve Unicode and retry IDs for each message type',
    () {
      final text = '🙂' * 201;
      final target = Message('12', '1', '2', 'c', text, DateTime.now(), 12);
      final preview = ReplyPreview.fromMessage(target);
      expect(preview.text.runes.length, 200);
      expect(preview.truncated, isTrue);
      expect(preview.preview, '${'🙂' * 200}…');
      final file = version(
        1,
        0,
        file: const Attachment('f', 'a.jpg', 5, 'image/jpeg'),
      );
      final now = DateTime.now();
      for (final item in [
        Outgoing('1', 'a', 'text', 'hello', now, replyTo: preview),
        Outgoing(
          '1',
          'a',
          'sticker',
          '',
          now,
          stickerId: '4',
          replyTo: preview,
        ),
        Outgoing(
          '1',
          'a',
          'file',
          '',
          now,
          file: PendingFile('x', 'a.jpg', 5, 'abc', fileId: 'f'),
          replyTo: preview,
        ),
        Outgoing(
          '1',
          'a',
          'forward',
          '',
          now,
          forward: PendingForward(file, 'a'),
          replyTo: preview,
        ),
      ]) {
        final retry = Outgoing.fromJson(jsonDecode(jsonEncode(item)));
        expect(retry.body, item.body);
        expect(retry.body['replyToMessageId'], '12');
        expect(retry.body.containsKey('replyTo'), isFalse);
        expect(retry.replyTo?.preview, preview.preview);
      }
      final nested = version(14, 0).withReply(preview);
      expect(
        ReplyPreview.fromMessage(nested).toJson().containsKey('replyTo'),
        isFalse,
      );
      final recalled = version(14, 2, recall: true);
      expect(
        Message.fromJson({...recalled.toJson(), 'replyTo': preview.toJson()})
            .replyTo,
        isNull,
      );
    },
  );

  test('original edits and recall refresh quotes across pages, stale arrivals and restart', () async {
    final root = await Directory.systemTemp.createTemp('tr-replies-');
    var cache = MessageCache(root);
    addTearDown(() async {
      cache.close();
      await root.delete(recursive: true);
    });
    final room = Conversation.fromJson(summary(latest: 70));
    final other = Conversation.fromJson(
      summary(latest: 70, membership: 'other'),
    );
    final timeline = Timeline(room);
    final target = version(1, 0);
    final quote = ReplyPreview.fromMessage(target);
    final reply = version(65, 0).withReply(quote);
    timeline.merge([reply]);
    timeline.replying = quote;
    expect(cache.put(room, [reply]), isTrue);
    expect(cache.put(other, [reply]), isTrue);
    final edited = version(1, 3);
    timeline.applyVersion(edited);
    expect(timeline.messages.single.replyTo?.text, edited.text);
    expect(timeline.replying?.text, edited.text);
    expect(cache.put(room, [edited]), isTrue);
    expect(cache.read(room, 65, 65)[65]!.replyTo?.text, edited.text);
    final recalled = version(1, 4, recall: true);
    timeline.applyVersion(recalled);
    timeline.merge([reply]);
    expect(timeline.messages.single.replyTo?.recalled, isTrue);
    expect(
      cache.put(room, [
        recalled,
        edited,
        reply,
        version(70, 0).withReply(quote),
      ]),
      isTrue,
    );
    cache.close();
    cache = MessageCache(root);
    for (final seq in [65, 70]) {
      final loaded = cache.read(room, seq, seq)[seq]!;
      expect(loaded.replyTo?.preview, '[消息已撤回]');
      expect(loaded.replyTo?.text, isEmpty);
      expect(loaded.changeSeq, 0);
    }
    expect(cache.read(other, 65, 65)[65]!.replyTo?.preview, target.preview);
  });

  test(
    'forwarding checks both conversations, message version and delivery',
    () async {
      final api = PreviewApi()..populate();
      final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'forward'));
      await repo.refresh();
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      final source = repo.rooms['1']!;
      final target = repo.rooms['2']!..draft = '草稿';
      final original = version(1, 0);
      source.merge([original]);
      final edited = source.applyVersion(version(1, 1));
      await expectLater(
        chat.forwardMessage(source, original, target),
        throwsA(isA<ChatError>()),
      );
      final blocked = repo.rooms['4']!;
      blocked.room = blocked.room.asReadOnly();
      expect(blocked.room.readOnly, isTrue);
      await expectLater(
        chat.forwardMessage(source, edited, blocked),
        throwsA(isA<ChatError>()),
      );
      expect(repo.outbox.items, isEmpty);
      api.fail = true;
      await expectLater(
        chat.forwardMessage(source, edited, target),
        throwsA(isA<ChatError>()),
      );
      expect(target.pending.single.state, Delivery.failed);
      expect(target.pending.single.text, edited.text);
      expect(target.draft, '草稿');
      source.applyVersion(version(1, 2, recall: true));
      await expectLater(
        chat.forwardMessage(source, edited, target),
        throwsA(isA<ChatError>()),
      );
      expect(api.posted, hasLength(1));
    },
  );

  test('v10 HTTP messages use server IDs, decimal versions, membership and paginated cursor', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = ChatApi(Uri.parse('http://127.0.0.1:${server.port}'), 'test');
    addTearDown(() async {
      api.close();
      await server.close(force: true);
    });
    final writes = <Json>[];
    final paths = <String>[];
    final room = Conversation.fromJson(summary());
    server.listen((request) async {
      paths.add('${request.method} ${request.uri}');
      if (request.method != 'GET') {
        writes.add(jsonDecode(await utf8.decoder.bind(request).join()));
      }
      final response = request.response;
      response.headers.contentType = ContentType.json;
      final data = switch (request.method) {
        'PATCH' => version(1, 11).toJson(),
        'POST' => version(1, 12, recall: true).toJson(),
        _ => {
          'items': [version(1, 12, recall: true).toJson()],
          'hasMore': true,
          'nextCursor': '12',
        },
      };
      response.write(jsonEncode({'data': data}));
      await response.close();
    });
    final updated = await api.editMessage(room, version(1, 9), '修改');
    expect(updated.editedAt, isNotNull);
    final recalled = await api.recallMessage(room, updated.id);
    expect(recalled.recalledBy, '2');
    expect(recalled.recalled, isTrue);
    final changes = await api.changes('1', 9);
    expect(changes.next, 12);
    expect(changes.items.single.preview, '[消息已撤回]');
    expect(paths, [
      'PATCH /api/v1/conversations/1/messages/1',
      'POST /api/v1/conversations/1/messages/1/recall',
      'GET /api/v1/conversations/1/messages/changes?afterChangeSeq=9&limit=100',
    ]);
    expect(writes, [
      {'membershipId': 'a', 'text': '修改', 'expectedChangeSeq': '9'},
      {'membershipId': 'a'},
    ]);
  });

  test('private, member, admin and owner permissions are scoped to the current role', () {
    Timeline room(String role, {bool group = true}) =>
        Timeline(Conversation.fromJson(summary(role: role, group: group)))
          ..members = [
            const Person('2', 'owner', 'owner'),
            const Person('3', 'admin', 'admin'),
            const Person('4', 'member'),
          ];
    final owner = version(1, 0);
    final admin = version(2, 0, sender: '3');
    final member = version(3, 0, sender: '4');
    final self = version(4, 0, sender: me.id);
    final attachment = version(
      5,
      0,
      sender: me.id,
      file: const Attachment('f', 'a.mp4', 1, 'video/mp4'),
    );
    expect(room('owner', group: false).canRecall(member, me.id), isFalse);
    expect(room('member').canRecall(member, me.id), isFalse);
    expect(room('admin').canRecall(owner, me.id), isFalse);
    expect(room('admin').canRecall(admin, me.id), isFalse);
    expect(room('admin').canRecall(member, me.id), isTrue);
    expect(room('owner').canRecall(admin, me.id), isTrue);
    expect(room('member').canRecall(attachment, me.id), isTrue);
    expect(room('member', group: false).canRecall(self, me.id), isTrue);
    expect(self.editableBy(me.id), isTrue);
    expect(attachment.editableBy(me.id), isFalse);
    expect(admin.editableBy(me.id), isFalse);
  });

  test('pushes update original rows and summaries without filling gaps or reviving a recall', () async {
    final api = PreviewApi();
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'a'));
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    final t = repo.put(
      Conversation.fromJson(summary(latest: 4, last: version(4, 0))),
    )..merge([version(1, 0)]);
    repo.accept(t, version(4, 0));
    void push(Message m, [String membership = 'a']) => chat.live.onEvent(
      m.recalled ? 'message.recalled' : 'message.edited',
      {'membershipId': membership, 'message': m.toJson()},
    );
    push(version(1, 10));
    push(version(1, 9));
    push(version(1, 12, recall: true), 'old');
    expect(t.messages.single.changeSeq, 10);
    push(version(4, 14, recall: true));
    push(version(4, 13));
    expect(t.room.last!.recalled, isTrue);
    expect(t.buffered[4]!.recalled, isTrue);
    expect(t.synced, 1);
    expect(t.completedChanges, 0);
    t.merge([version(1, 0), version(2, 0), version(3, 0), version(4, 0)]);
    repo.put(Conversation.fromJson(summary(latest: 4, last: version(4, 0))));
    expect(t.messages.last.recalled, isTrue);
    expect(t.messages.first.changeSeq, 10);
    expect(t.room.last!.preview, '[消息已撤回]');
    expect(chat.alerts.banner, isNull);
  });

  test('edited texts reject blank, oversized and stale updates and leave the latest intact', () async {
    final api = PreviewApi()..populate();
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'a'));
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    await repo.refresh();
    final t = repo.rooms['1']!;
    await repo.history(t);
    final m = t.messages.lastWhere((m) => m.sender == me.id);
    for (final text in ['   ', '字' * 5500]) {
      await expectLater(
        chat.editMessage(t, m, text),
        throwsA(isA<ChatError>()),
      );
    }
    api.updateMessage(t.room, m.id, text: '另一台设备');
    await expectLater(
      chat.editMessage(t, m, '我的修改'),
      throwsA(
        isA<ChatError>().having((e) => e.code, 'code', 'MESSAGE_CHANGED'),
      ),
    );
    await chat.sync();
    expect(t.latestVersion(m).text, '另一台设备');
    expect(t.messages.length, 7);
  });

  group('durable change sync', () {
    late Directory root;
    late _Changes api;
    late AttachmentCache cache;
    late ChatRepository repo;
    void open() {
      cache = AttachmentCache(root, api.files);
      repo = ChatRepository(api, me, Outbox(MemoryStore(), 'a'), cache: cache);
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('tr-changes-');
      api = _Changes();
      api.rows.add({
        ...summary(latest: 3, last: version(3, 0)),
        'latestChangeSeq': '10',
      });
      open();
    });
    tearDown(() async {
      await cache.close();
      api.close();
      await root.delete(recursive: true);
    });

    test('failed second page is replayed, sparse changes checkpoint only captured target, offline restart survives', () async {
      final t = repo.put(
        Conversation.fromJson(summary(latest: 3, last: version(3, 0))),
      );
      final original = version(
        2,
        0,
        file: const Attachment('f', 'old.jpg', 1, 'image/jpeg'),
      );
      cache.messages.put(t.room, [version(1, 0), original]);
      cache.workspace.indexFiles(t.room, [
        GroupFile.fromMessage(original, '林夏'),
      ]);
      expect(
        cache.workspace.files(t.room, FileCategory.all, null),
        hasLength(1),
      );
      repo.localHistory(t);
      await expectLater(repo.refresh(), throwsA(isA<ChatError>()));
      expect(cache.messages.completed(t.room), 0);
      expect(t.messages.first.changeSeq, 4);
      api.failSecond = false;
      await repo.refresh();
      expect(api.requests, [0, 4, 0, 4]);
      expect(t.messages[1].recalled, isTrue);
      expect(t.messages[1].file, isNull);
      expect(cache.messages.completed(t.room), 10);
      expect(cache.workspace.files(t.room, FileCategory.all, null), isEmpty);
      cache.messages.put(t.room, [version(1, 0), original]);
      await cache.close();
      open();
      repo.restore();
      final restored = repo.rooms['1']!;
      repo.localHistory(restored);
      expect(restored.messages[0].changeSeq, 4);
      expect(restored.messages[1].recalled, isTrue);
      expect(restored.messages[1].file, isNull);
      await repo.refresh();
      expect(api.requests, [0, 4, 0, 4]);
      api.rows.first['latestChangeSeq'] = '12';
      await repo.refresh();
      expect(api.requests.last, 10);
      expect(cache.messages.completed(restored.room), 12);
    });

    test(
      'late pushes after restart respect unopened edits and recalls',
      () async {
        final t = repo.put(Conversation.fromJson(api.rows.first));
        repo.applyChanges(t, [version(1, 8), version(2, 10, recall: true)]);
        await cache.close();
        open();
        repo.restore();
        final restored = repo.rooms['1']!;
        expect(restored.messages, isEmpty);
        repo.applyChanges(restored, [version(1, 5)]);
        repo.accept(
          restored,
          version(
            2,
            0,
            file: const Attachment('f', 'old.jpg', 1, 'image/jpeg'),
          ),
        );
        expect(restored.changedAt(1)?.changeSeq, 8);
        expect(restored.isRecalled('2'), isTrue);
        expect(
          cache.workspace.files(restored.room, FileCategory.all, null),
          isEmpty,
        );
        await repo.history(restored);
        expect(restored.messages.map((m) => m.changeSeq), [8, 10, 0]);
        expect(restored.messages[1].file, isNull);
        repo.applyChanges(restored, [version(1, 12)]);
        expect(restored.messages.first.changeSeq, 12);
      },
    );

    test(
      'rejoining prevents a late change page from touching either membership',
      () async {
        api.hold = Completer();
        final call = repo.refresh();
        await Future<void>.delayed(Duration.zero);
        final old = repo.rooms['1']!;
        final next = repo.put(
          Conversation.fromJson(summary(membership: 'next')),
        );
        api.hold!.complete();
        await call;
        expect(cache.messages.completed(next.room), 0);
        expect(cache.messages.read(old.room, 1, 2), isEmpty);
        expect(cache.messages.read(next.room, 1, 2), isEmpty);
      },
    );
  });
}
