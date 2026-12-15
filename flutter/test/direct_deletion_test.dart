import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

void main() {
  test(
    'DELETE direct sends membership and verifies the returned identity',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = ChatApi(Uri.parse('http://127.0.0.1:${server.port}'));
      addTearDown(() async {
        api.close();
        await server.close(force: true);
      });
      final room = Conversation.fromJson(
        summary(group: false, membership: '42'),
      );
      var calls = 0;
      server.listen((request) async {
        expect(request.method, 'DELETE');
        expect(request.uri.path, '/api/v1/conversations/1/direct');
        expect(request.uri.queryParameters, {'membershipId': '42'});
        expect(await request.isEmpty, isTrue);
        calls++;
        request.response.write(
          jsonEncode({
            'data': {
              'conversationId': '1',
              'membershipId': calls == 1 ? '42' : '43',
              'active': false,
            },
          }),
        );
        await request.response.close();
      });
      await api.deleteDirect(room);
      await expectLater(api.deleteDirect(room), throwsA(isA<ChatError>()));
      await expectLater(
        api.deleteDirect(Conversation.fromJson(summary())),
        throwsA(isA<ChatError>()),
      );
      expect(calls, 2);
    },
  );

  test('read-only push stops delivery and old events cannot affect a new membership', () async {
    final api = PreviewApi()..populate();
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'device'));
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    await repo.refresh();
    final t = repo.rooms['2']!;
    final original = t.room;
    await chat.load(t);
    final pending = Outgoing('2', 'm2', 'p', 'draft', DateTime.now());
    t.pending.add(pending);
    repo.outbox.items['p'] = pending;
    const event = {
      'conversationId': '2',
      'membershipId': 'm2',
      'active': true,
      'readOnly': true,
    };
    chat.live.onEvent('conversation.changed', event);
    expect(t.room.readOnly, isTrue);
    expect(t.pending, isEmpty);
    expect(repo.outbox.items, isEmpty);
    expect(t.messages, hasLength(1));
    await chat.send(t, 'blocked');
    await chat.sendFile(t, PendingFile('dummy', 'sample', 1, 'f'));
    await chat.deliver(t, pending);
    expect(api.posted, isEmpty);
    expect(t.pending, isEmpty);
    final own = Message('x', '2', me.id, 'c', 'text', DateTime.now(), 1);
    await expectLater(
      chat.editMessage(t, own, 'blocked'),
      throwsA(isA<ChatError>()),
    );
    await expectLater(chat.recallMessage(t, own), throwsA(isA<ChatError>()));
    repo.insert(original);
    expect(t.room.readOnly, isTrue);
    final fresh = Conversation.fromJson({
      ...original.header,
      'membershipId': 'new',
      'visibleFromSeq': '2',
      'unreadCount': '0',
      'readSeq': '1',
    });
    repo.insert(fresh);
    chat.live.onEvent('conversation.changed', event);
    chat.live.onEvent('conversation.changed', {...event, 'active': false});
    expect(repo.rooms['2']!.room, same(fresh));
    expect(repo.rooms['2']!.messages, isEmpty);
    expect(chat.canSend(repo.rooms['2']!), isTrue);
    await expectLater(chat.deleteDirect(t), throwsA(isA<ChatError>()));
    await expectLater(
      chat.deleteDirect(repo.rooms['1']!),
      throwsA(isA<ChatError>()),
    );
  });

  test('sync preserves cached pages and files across read-only restart, re-add isolates them', () async {
    final dir = await Directory.systemTemp.createTemp('tr-direct-');
    final api = PreviewApi();
    final store = MemoryStore();
    ChatRepository open() => ChatRepository(
      api,
      me,
      Outbox(store, 'device'),
      cache: AttachmentCache(dir, api.files),
    );
    var repo = open();
    addTearDown(() async {
      await repo.cache!.close();
      api.close();
      await dir.delete(recursive: true);
    });
    const attachment = Attachment('one', 'note.txt', 3, 'text/plain');
    final source = await File('${dir.path}/source').writeAsString('abc');
    final rows = [
      for (var i = 1; i <= 33; i++)
        Message(
          'm$i',
          '1',
          '2',
          'c$i',
          i == 33 ? '' : 'row$i',
          DateTime.now(),
          i,
          file: i == 33 ? attachment : null,
        ),
    ];
    final header = summary(group: false, latest: 33, last: rows.last);
    api.rows.add(header);
    api.files.paths[attachment.id] = source;
    await repo.refresh();
    final room = repo.rooms['1']!.room;
    await repo.cache!.original(room, attachment);
    repo.cache!.messages.put(room, rows);
    header.addAll(room.asReadOnly().header);
    header.remove('lastMessage');
    await repo.refresh();
    expect(repo.rooms['1']!.room.readOnly, isTrue);
    await repo.cache!.close();
    repo = open()..restore();
    final t = repo.rooms['1']!;
    expect(t.room.readOnly, isTrue);
    expect(t.room.visibleFrom, 34);
    await repo.history(t);
    expect(t.messages, hasLength(30));
    expect(t.hasOlder, isTrue);
    await repo.history(t, older: true);
    expect(t.messages, hasLength(33));
    expect(
      (await repo.localFiles(t, FileCategory.all, null)).items.single.file.id,
      'one',
    );
    expect(
      await (await repo.cache!.original(t.room, attachment)).readAsString(),
      'abc',
    );
    await expectLater(
      repo.cache!.original(
        t.room,
        const Attachment('missing', 'x', 1, 'text/plain'),
      ),
      throwsA(isA<ChatError>()),
    );
    header.addAll({'membershipId': 'new', 'readOnly': false});
    await repo.refresh();
    final fresh = repo.rooms['1']!;
    await repo.history(fresh);
    expect(fresh.messages, isEmpty);
    expect(
      (await repo.localFiles(fresh, FileCategory.all, null)).items,
      isEmpty,
    );
    expect(repo.cache!.messages.page(t.room), isNotEmpty);
  });
}
