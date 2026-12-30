import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';

import 'support/fixtures.dart';

void main() {
  late PreviewApi api;
  late MemoryStore store;
  late ChatRepository repo;
  late ChatController chat;
  setUp(() async {
    api = PreviewApi()..populate();
    store = MemoryStore();
    repo = ChatRepository(api, me, Outbox(store, 'session'));
    chat = ChatController(repo, () {});
    await repo.refresh();
  });
  tearDown(() => chat.dispose());
  test(
    'local mention reminders skip own messages, stale versions and recalls',
    () {
      final t = repo.rooms['1']!;
      t.members = [me, lin, const Person('8', '林一一')];
      Message item(
        int seq,
        String text, {
        String sender = '2',
        int version = 0,
        bool recalled = false,
      }) => Message(
        'm$seq',
        '1',
        sender,
        'c$seq',
        text,
        DateTime.now(),
        seq,
        changeSeq: version,
        recalledBy: recalled ? sender : null,
      );
      repo.accept(t, item(8, '@林一一 你好'));
      repo.accept(t, item(9, '@林一 自己', sender: me.id));
      repo.accept(t, item(10, '＠林一 看一下'));
      repo.accept(t, item(11, '@林一 明天'));
      expect(t.mentions.items.map((m) => m.seq), [10, 11]);
      repo.applyChanges(t, [item(10, '已修改', version: 1)]);
      repo.accept(t, item(10, '＠林一 看一下'));
      expect(t.mentions.after(7)?.seq, 11);
      repo.applyChanges(t, [item(11, '', version: 2, recalled: true)]);
      expect(t.mentions.items, isEmpty);
      expect(t.room.read, 7);
    },
  );

  test('private chats ignore @ reminders and retain a dismissed-read jump', () {
    final t = repo.rooms['2']!;
    expect(t.unreadJumpSeq, 1);
    expect(t.unreadJumpCount, 1);
    final privateMessage = Message(
      'private-2',
      '2',
      '2',
      'c-private-2',
      '@林一 请看一下',
      DateTime.now(),
      2,
    );
    repo.accept(t, privateMessage);
    expect(t.mentions.items, isEmpty);

    t.replaceSummary(
      Conversation.fromJson({
        ...t.room.header,
        'latestSeq': '2',
        'readSeq': '2',
        'unreadCount': '0',
        'lastMessage': privateMessage.toJson(),
        'lastActivityAt': DateTime.now().toIso8601String(),
      }),
    );
    expect(t.room.unread, 0);
    expect(t.unreadJumpSeq, 1);

    t.dismissUnreadJump();
    final next = Message(
      'private-3',
      '2',
      '2',
      'c-private-3',
      '新消息',
      DateTime.now(),
      3,
    );
    t.replaceSummary(
      Conversation.fromJson({
        ...t.room.header,
        'latestSeq': '3',
        'readSeq': '2',
        'unreadCount': '1',
        'lastMessage': next.toJson(),
        'lastActivityAt': DateTime.now().toIso8601String(),
      }),
    );
    expect(t.unreadJumpSeq, 3);
    expect(t.unreadJumpCount, 1);
  });

  test('server address and proxy prefix', () {
    expect(
      parseServer(' https://example.org/chat/ ').toString(),
      'https://example.org/chat',
    );
    for (final url in [
      'ftp://example.org',
      'https://user@example.org',
      'http://example.org?x=y',
      'bad',
    ]) {
      expect(() => parseServer(url), throwsA(isA<ChatError>()));
    }
  });
  test('sequence sorting, gap catch-up and duplicate pushes', () {
    final t = Timeline(Conversation.fromJson(summary(latest: 11)));
    Message m(int n) =>
        Message('$n', '1', '2', 'client$n', 'hello', DateTime.now(), n);
    t.merge([m(8), m(9)], moreBefore: true);
    expect(t.append(m(11)), false);
    expect(t.synced, 9);
    t.merge([m(10), m(11)]);
    expect(t.append(m(11)), false);
    t.merge([m(7), m(8)], moreBefore: false);
    expect(t.messages.map((m) => m.seq), [7, 8, 9, 10, 11]);
    expect(t.hasOlder, false);
  });
  test('read position cannot go backwards across devices', () {
    final t = repo.rooms['2']!;
    Json receipt(String seq) => {
      'conversationId': '2',
      'membershipId': 'm2',
      'readSeq': seq,
      'unreadCount': '0',
    };
    expect(t.room.applyReceipt(receipt('1')), true);
    expect(t.room.applyReceipt(receipt('0')), false);
    t.replaceSummary(Conversation.fromJson(api.rows[1]));
    expect(t.room.read, 1);
    expect(t.room.unread, 0);
  });
  test('failed item restores and retries with original id', () async {
    final t = repo.rooms['1']!;
    await repo.history(t);
    api.fail = true;
    await chat.send(t, '消息');
    expect(t.pending.single.state, Delivery.failed);
    final restored = Outbox(store, 'session');
    await restored.restore();
    expect(restored.items.values.single.clientId, api.posted.single);
    expect(restored.items.values.single.text, '消息');
    api.fail = false;
    await chat.deliver(t, t.pending.single);
    expect(api.posted.length, 2);
    expect(api.posted.toSet().length, 1);
    expect(t.pending, isEmpty);
    repo.accept(t, api.messages['1']!.last);
    expect(t.messages.where((m) => m.text == '消息').length, 1);
    expect(store.values, isEmpty);
  });
  test('rejoining isolates drafts, pending messages and history', () async {
    final old = repo.rooms['1']!;
    await repo.history(old);
    api.fail = true;
    await chat.send(old, '仅限本次入群');
    old.draft = 'draft';
    api.rows.first['membershipId'] = 'new';
    await repo.refresh();
    final current = repo.rooms['1']!;
    expect(current.pending, isEmpty);
    expect(current.draft, isEmpty);
    expect(current.messages, isEmpty);
    expect(store.values, isEmpty);
    await repo.forget('1', old.room.membership);
    expect(repo.owns(current), true);
    expect(repo.owns(old), false);
    await chat.deliver(old, old.pending.single);
    expect(api.posted.length, 1);
  });
  test('group role capabilities', () {
    final owner = Conversation.fromJson(summary());
    final admin = Conversation.fromJson(summary(role: 'admin'));
    final member = Conversation.fromJson(summary(role: 'member'));
    expect(owner.canChangeRole(lin), true);
    expect(owner.canRemove(lin), false);
    expect(admin.canChangeRole(joe), false);
    expect(admin.canRemove(joe), true);
    expect(member.canManage, false);
    expect(member.canRemove(joe), false);
  });
}
