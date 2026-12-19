import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';

import 'support/fixtures.dart';

class _Api extends PreviewApi {
  ChatError? reject;
  final requests = <Json>[];
  @override
  Future<Message> send(Outgoing item) {
    requests.add(item.body);
    if (item.serverForward && reject != null) throw reject!;
    return super.send(item);
  }
}

void main() {
  const file = Attachment('7', 'wave.gif', 3, 'image/gif', isAnimated: true);
  const invalid = ChatError('附件已失效', 410, null, 'FILE_INVALID');
  final message = Message(
    '8',
    '1',
    '2',
    'source',
    '',
    DateTime.now(),
    8,
    file: file,
  );
  final groupFile = GroupFile.fromMessage(message, 'sender');
  final stale = Message.fromJson({
    ...message.toJson(),
    'changeSeq': '2',
    'file': {...file.toJson(), 'isInvalid': true},
  });
  late Directory root;
  late AttachmentCache cache;
  late ChatController chat;
  late Timeline source, target;
  late _Api api;
  late File original;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-forward-');
    api = _Api()..populate();
    cache = AttachmentCache(root, api.files);
    final repo = ChatRepository(
      api,
      me,
      Outbox(MemoryStore(), 'forward'),
      cache: cache,
    );
    await repo.refresh();
    chat = ChatController(repo, () {});
    source = repo.rooms['1']!..merge([message]);
    target = repo.rooms['2']!
      ..merge(api.messages['2']!)
      ..draft = 'draft';
    original = await File('${root.path}/original.gif').writeAsString('abc');
    api.files.metadata[file.id] = file;
    api.files.paths[file.id] = original;
  });

  tearDown(() async {
    await cache.close();
    chat.dispose();
    await root.delete(recursive: true);
  });

  test('server forward works without a local file or an upload', () async {
    expect(await cache.lookup(source.room, file), isNull);
    await chat.forwardMessage(source, groupFile, target);
    expect(api.requests.single['sourceFileId'], file.id);
    expect(api.files.owned, isEmpty);
    expect(target.messages.last.file!.id, isNot(file.id));
    expect(target.messages.last.file!.isAnimated, isTrue);
    expect(target.draft, 'draft');
    expect(target.pending, isEmpty);
  });

  test(
    'forwarding a downloaded file opens the new ID offline by message hash',
    () async {
      final incoming = Message.fromJson({
        ...message.toJson(),
        'file': {
          ...file.toJson(),
          'sha256': sha256.convert('abc'.codeUnits).toString(),
          'sha256Source': 'client',
        },
      });
      source.merge([incoming]);
      final local = await chat.original(source, incoming.file!, (_) {});
      await cache.thumbnail(source.room, incoming.file!);
      await chat.forwardMessage(source, incoming, target);
      final sent = target.messages.last.file!;
      expect(sent.id, isNot(file.id));
      expect(sent.sha256, incoming.file!.sha256);
      expect(sent.sha256Source, 'client');
      cache.localOnly = true;
      expect(
        (await chat.original(
          target,
          sent,
          (_) => fail('download started'),
        )).path,
        local.path,
      );
      expect(await cache.thumbnail(target.room, sent), 'abc'.codeUnits);
      expect(cache.downloads.isEmpty, isTrue);
    },
  );

  for (final fromPush in [true, false]) {
    test(
      'invalid file uses complete local bytes and animation metadata (push: $fromPush)',
      () async {
        await cache.warm(source.room, file, source: original);
        if (fromPush) {
          chat.live.onEvent('message.file_invalidated', {
            'membershipId': source.room.membership,
            'message': stale.toJson(),
          });
          expect(source.messages.last.file!.isInvalid, isTrue);
          expect(
            cache.messages.read(source.room, 8, 8)[8]!.file!.isInvalid,
            isTrue,
          );
          expect(
            cache.workspace
                .files(source.room, FileCategory.image, null)
                .first
                .file
                .isInvalid,
            isTrue,
          );
        }
        api.reject = invalid;
        await chat.forwardMessage(source, groupFile, target);
        expect(api.requests.length, fromPush ? 1 : 2);
        if (!fromPush) {
          expect(api.requests.first['sourceFileId'], file.id);
          expect(
            api.requests.first['clientMessageId'],
            isNot(api.requests.last['clientMessageId']),
          );
        }
        expect(api.requests.last['type'], 'file');
        expect(api.requests.last, isNot(contains('sourceFileId')));
        final sent = target.messages.last.file!;
        expect(sent.name, file.name);
        expect(sent.isAnimated, isTrue);
        expect(sent.mediaType, file.mediaType);
        expect(sent.isInvalid, isFalse);
        expect(await api.files.owned.single.readAsString(), 'abc');
        expect(
          await (await cache.lookup(source.room, file))!.readAsString(),
          'abc',
        );
        expect(chat.repo.outbox.items, isEmpty);
      },
    );
  }

  test(
    'missing, truncated or thumbnail-only cache cannot replace the original',
    () async {
      await cache.warm(source.room, file, source: original);
      final full = (await cache.lookup(source.room, file))!;
      expect(await cache.lookup(source.room, file, thumb: true), isNotNull);
      await full.writeAsString('x');
      await original.copy('${full.path}.part');
      for (final remove in [false, true]) {
        if (remove) await full.delete();
        await expectLater(
          chat.forwardMessage(source, stale, target),
          throwsA(
            isA<ChatError>().having(
              (e) => e.message,
              'message',
              contains('没有完整缓存'),
            ),
          ),
        );
      }
      expect(api.requests, isEmpty);
      expect(api.files.owned, isEmpty);
      await expectLater(
        cache.original(source.room, stale.file!),
        throwsA(isA<ChatError>()),
      );
      expect(await cache.lookup(source.room, file), isNull);
    },
  );

  test('recalled, inaccessible, oversized and quota failures never upload cached bytes', () async {
    await cache.warm(source.room, file, source: original);
    for (final (status, code) in [
      (404, 'NOT_FOUND'),
      (403, 'MEMBERSHIP_INVALID'),
      (413, 'FILE_TOO_LARGE'),
      (413, 'FILE_QUOTA'),
      (409, 'IDEMPOTENCY_CONFLICT'),
    ]) {
      api.reject = ChatError('rejected', status, null, code);
      await expectLater(
        chat.forwardMessage(source, message, target),
        throwsA(isA<ChatError>()),
      );
    }
    expect(api.requests, hasLength(5));
    expect(api.files.owned, isEmpty);
    source.applyVersion(
      Message.fromJson({
        ...message.toJson(),
        'type': 'recalled',
        'changeSeq': '3',
        'recalledAt': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    await expectLater(
      chat.forwardMessage(source, stale, target),
      throwsA(isA<ChatError>()),
    );
    expect(api.requests, hasLength(5));
    expect(api.files.owned, isEmpty);
  });

  test(
    'a cached recall or a changed membership blocks a restored upload',
    () async {
      await cache.warm(source.room, file, source: original);
      final queue = chat.repo.outbox;
      final item = Outgoing(
        target.room.id,
        target.room.membership,
        ChatApi.newId(),
        '',
        DateTime.now(),
        forward: PendingForward(stale, source.room.membership),
      );
      target.pending.add(item);
      queue.items[item.clientId] = item;
      final recalled = Message.fromJson({
        ...message.toJson(),
        'type': 'recalled',
        'changeSeq': '3',
        'recalledAt': DateTime.now().toUtc().toIso8601String(),
      });
      cache.messages.put(source.room, [recalled]);
      await chat.deliver(target, item);
      expect(item.error, contains('已撤回'));
      chat.repo.put(Conversation.fromJson(summary(membership: 'new')));
      await chat.deliver(target, item);
      expect(item.error, contains('原会话已失效'));
      expect(api.requests, isEmpty);
      expect(api.files.owned, isEmpty);
    },
  );

  test(
    'unconfirmed forwards retain their ID even after invalidation and restart',
    () async {
      api.reject = const ChatError('storage unavailable', 503, Duration.zero);
      await expectLater(
        chat.forwardMessage(source, message, target),
        throwsA(isA<ChatError>()),
      );
      final queue = chat.repo.outbox;
      final restored = Outbox(queue.store, 'forward');
      await restored.restore();
      final item = restored.items.values.single;
      expect(api.requests.map((r) => r['clientMessageId']).toSet(), {
        item.clientId,
      });
      source.applyVersion(stale);
      target.pending
        ..clear()
        ..add(item);
      queue.items[item.clientId] = item;
      api.reject = null;
      await chat.deliver(target, item);
      expect(api.requests.last, api.requests.first);
      expect(api.files.owned, isEmpty);
      expect(target.pending, isEmpty);
    },
  );
}
