import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/background_refresh.dart';
import 'package:tr_chat/application/desktop_tray.dart';
import 'package:tr_chat/application/download_notifications.dart';
import 'package:tr_chat/application/message_alerts.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_notifications.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/live_connection.dart' as live;
import 'package:tr_chat/domain/alerts.dart';
import 'package:tr_chat/domain/downloads.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

class _Device implements NotificationDevice {
  @override
  void Function(String)? onOpen;
  bool allow = true, running = false, failStart = false;
  final shown = <MessageAlert>[];
  final silentModes = <bool>[];
  @override
  Future<bool> authorize({required bool request}) async {
    requests.add(request);
    return allow;
  }

  final requests = <bool>[];
  @override
  Future<void> background(bool enable) async {
    if (enable && failStart) throw StateError('service unavailable');
    running = enable;
  }

  @override
  Future<void> show(
    MessageAlert alert, {
    required bool silent,
    int unread = 1,
  }) async {
    shown.add(alert);
    silentModes.add(silent);
  }

  @override
  Future<void> downloads(String target, DownloadSummary? summary) async {}

  final badges = <int>[];
  @override
  Future<void> badge(Map<String, int> unread) async {
    badges.add(unread.values.fold<int>(0, (n, count) => n + count));
  }

  @override
  Future<void> clear() async {
    shown.clear();
  }

  @override
  Future<void> dismiss(String target) async {
    shown.removeWhere((alert) => alert.target == target);
  }
}

void main() {
  late ChatController chat;
  late PreviewApi api;
  late MemoryStore store;
  late _Device device;
  setUp(() async {
    api = PreviewApi()..populate();
    store = MemoryStore();
    device = _Device();
    final repo = ChatRepository(api, me, Outbox(store, 'test'));
    chat = ChatController(repo, () {}, notificationDevice: device);
    chat.live.state = live.ConnectionState.online;
    await chat.sync(full: true);
  });
  tearDown(() => chat.dispose());

  testWidgets('download notifications skip fast jobs and clear on completion', (
    tester,
  ) async {
    final queue = Downloads();
    final updates = <DownloadSummary?>[];
    final alerts = DownloadNotifications(
      queue,
      (value) async => updates.add(value),
    );
    alerts.start();
    final room = Conversation.fromJson(summary());
    final first = DownloadItem(
      const Attachment('a', 'a', 100, 'text/plain'),
      room,
    );
    final next = DownloadItem(
      const Attachment('b', 'b', 300, 'text/plain'),
      room,
    );
    queue.start(first);
    await tester.pump(const Duration(milliseconds: 300));
    queue.remove(first);
    await tester.pump(const Duration(seconds: 2));
    expect(updates, [null]);
    queue
      ..start(first)
      ..progress(first, .5)
      ..enqueue(next);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(updates.last, (active: 1, waiting: 1, received: 50, total: 100));
    queue
      ..start(next)
      ..progress(next, .1)
      ..progress(next, .5);
    await tester.pump(const Duration(seconds: 1));
    expect(updates.last, (active: 2, waiting: 0, received: 200, total: 400));
    expect(updates.last!.percent, 50);
    await tester.pump(const Duration(seconds: 3));
    expect(updates, hasLength(3));
    queue
      ..remove(first)
      ..remove(next);
    await tester.pump(const Duration(milliseconds: 250));
    expect(updates.last, isNull);
    queue.start(first);
    await tester.pump(const Duration(seconds: 2));
    expect(updates.last, isNotNull);
    await alerts.stop();
    expect(updates.last, isNull);
    queue.dispose();
  });

  Message sample(int seq, {String id = '2', String sender = '2'}) =>
      Message('m$seq', id, sender, 'c$seq', '聊天内容', DateTime.now(), seq);
  void push(Message m, {String? membership}) => chat.live.onEvent(
    'message.created',
    {'membershipId': membership ?? 'm${m.roomId}', 'message': m.toJson()},
  );

  test(
    'editing or recalling a message invalidates only its own notification',
    () async {
      await chat.alerts.save(
        const AlertSettings(mode: AlertMode.system, preview: true),
      );
      push(sample(2));
      push(sample(3));
      void recall(int seq) => chat.live.onEvent('message.recalled', {
        'membershipId': 'm2',
        'message': {
          ...sample(seq).toJson(),
          'type': 'recalled',
          'changeSeq': '$seq',
          'recalledBy': '2',
          'recalledAt': DateTime.now().toIso8601String(),
        },
      });
      recall(2);
      expect(device.shown, hasLength(2));
      recall(3);
      expect(device.shown, isEmpty);
      push(sample(3));
      expect(device.shown, isEmpty);
    },
  );

  test(
    'filters self, stale membership, duplicate pushes and disabled groups',
    () async {
      expect(
        await chat.alerts.save(
          const AlertSettings(mode: AlertMode.silent, groups: false),
        ),
        isTrue,
      );
      expect(device.running, isTrue);
      expect(chat.alerts.canRun, isTrue);
      push(sample(2, sender: '1'));
      push(sample(3), membership: 'old');
      push(sample(8, id: '1'));
      expect(device.shown, isEmpty);
      push(sample(3));
      push(sample(3));
      expect(device.shown.single.title, 'TR Chat');
      expect(device.shown.single.body, isNot(contains('聊天内容')));
      expect(device.silentModes.single, isTrue);
      device.onOpen!(device.shown.single.target);
      expect(chat.alerts.takeOpen(), '2');
      device.onOpen!('invalid');
      expect(chat.alerts.takeOpen(), isNull);
      await chat.alerts.save(const AlertSettings(mode: AlertMode.off));
      expect(device.running, isFalse);
      expect(device.shown, isEmpty);
      push(sample(4));
      expect(chat.alerts.banner, isNull);
    },
  );

  test(
    'badge totals messages and follows receipts, removal and logout',
    () async {
      await chat.alerts.restore();
      await Future<void>.delayed(Duration.zero);
      expect(device.badges.last, 2);
      final room = chat.repo.rooms['2']!.room;
      room.unread = 5;
      chat.alerts.reconcile(foreground: true, visible: null);
      await Future<void>.delayed(Duration.zero);
      expect(device.badges.last, 6);
      chat.live.onEvent('read.updated', {
        'membershipId': room.membership,
        'conversationId': room.id,
        'readSeq': '${room.latest}',
        'unreadCount': '0',
      });
      await Future<void>.delayed(Duration.zero);
      expect(device.badges.last, 1);
      chat.live.onEvent('conversation.changed', {
        'conversationId': '3',
        'membershipId': 'm3',
        'active': false,
      });
      await Future<void>.delayed(Duration.zero);
      expect(device.badges.last, 0);
      room.unread = 4;
      chat.alerts.reconcile(foreground: true, visible: null);
      await Future<void>.delayed(Duration.zero);
      expect(device.badges.last, 4);
      await chat.alerts.stop();
      expect(device.badges.last, 0);
    },
  );

  test('Android banners use system notifications only in background', () async {
    final alerts = MessageAlerts(chat.repo, device, () {}, android: true);
    addTearDown(alerts.stop);
    await alerts.save(const AlertSettings(mode: AlertMode.inApp));
    final t = chat.repo.rooms['2']!;
    alerts.receive(t, sample(2), foreground: true, viewing: false);
    expect(alerts.banner, isNotNull);
    expect(device.shown, isEmpty);
    alerts.receive(t, sample(3), foreground: false, viewing: false);
    expect(device.shown, hasLength(1));
    expect(device.requests.single, isTrue);
    await alerts.save(
      const AlertSettings(mode: AlertMode.inApp, background: false),
    );
    alerts.receive(t, sample(4), foreground: false, viewing: false);
    expect(device.shown, isEmpty);
  });

  test(
    'Android retries a failed service on resume without losing permission',
    () async {
      final alerts = MessageAlerts(chat.repo, device, () {}, android: true);
      addTearDown(alerts.stop);
      device.failStart = true;
      await alerts.restore();
      expect(alerts.warning, isNotNull);
      final t = chat.repo.rooms['2']!;
      alerts.receive(t, sample(2), foreground: false, viewing: false);
      expect(device.shown, hasLength(1));
      device.failStart = false;
      await alerts.resume();
      expect(device.running, isTrue);
      expect(alerts.warning, isNull);
    },
  );

  test(
    'ignoring tray alerts preserves unread counts until new messages arrive',
    () {
      final tray = TrayUnread();
      final first = Conversation.fromJson(summary(latest: 3, unread: 2));
      final second = Conversation.fromJson(
        summary(id: '2', membership: 'b', latest: 7, unread: 4),
      );
      tray.update([first, second]);
      tray.ignore();
      tray.update([first, second]);
      expect(tray.flashing, isNull);
      expect(tray.rows, hasLength(2));
      expect(first.unread, 2);
      expect(second.unread, 4);
      final next = Conversation.fromJson(summary(latest: 4, unread: 3));
      tray.update([next, second]);
      expect(tray.flashing, same(next));
      next.unread = 0;
      tray.update([next, second]);
      expect(tray.flashing, isNull);
      expect(tray.rows.single, same(second));
    },
  );

  test('first launch asks once and defaults to system notifications', () async {
    await chat.alerts.restore();
    await chat.alerts.restore();
    expect(device.requests, [true, false]);
    expect(chat.alerts.settings.mode, AlertMode.system);
    push(sample(2));
    expect(device.shown.single.body, '你有一条新消息');
    expect(chat.alerts.banner, isNull);
  });

  test('declining on first launch still allows foreground and background connection', () async {
    device.allow = false;
    await chat.alerts.restore();
    expect(device.running, isTrue);
    push(sample(2));
    expect(chat.alerts.banner, isNotNull);
    expect(device.shown, isEmpty);
    chat.visibility(false);
    expect(chat.alerts.banner, isNull);
  });

  test(
    'saved in-app mode keeps the socket without posting background alerts',
    () async {
      store.values[chat.alerts.key] = const AlertSettings(mode: AlertMode.inApp)
          .encode();
      await chat.alerts.restore();
      expect(chat.alerts.settings.mode, AlertMode.inApp);
      expect(device.requests, isEmpty);
      expect(device.running, isTrue);
      chat.visibility(false);
      expect(chat.live.state, live.ConnectionState.online);
      push(sample(2));
      expect(chat.alerts.banner, isNull);
      expect(device.shown, isEmpty);
      chat.visibility(true);
      await chat.alerts.save(const AlertSettings(background: false));
      chat.visibility(false);
      expect(device.running, isFalse);
      expect(chat.live.state, live.ConnectionState.paused);
    },
  );

  test('active room is quiet until backgrounded, reads stay paused', () async {
    await chat.alerts.save(
      const AlertSettings(mode: AlertMode.system, preview: true),
    );
    chat.select('2');
    push(sample(2));
    expect(device.shown, isEmpty);
    final read = chat.active!.room.read;
    chat.visibility(false);
    expect(chat.live.state, live.ConnectionState.online);
    push(sample(3));
    expect(device.shown.single.body, '聊天内容');
    expect(device.shown.single.title, '林夏');
    expect(chat.active!.room.read, read);
    chat.stop();
    expect(device.running, isFalse);
    expect(device.onOpen, isNull);
  });

  test('permission denial keeps in-app fallback, opt out pauses background connection', () async {
    device.allow = false;
    expect(
      await chat.alerts.save(const AlertSettings(mode: AlertMode.system)),
      isFalse,
    );
    push(sample(2));
    expect(chat.alerts.banner?.body, '你有一条新消息');
    device.allow = true;
    await chat.alerts.save(
      const AlertSettings(mode: AlertMode.system, background: false),
    );
    expect(
      AlertSettings.decode(store.values[chat.alerts.key]).background,
      isFalse,
    );
    chat.visibility(false);
    expect(chat.live.state, live.ConnectionState.paused);
  });

  test(
    'iOS refresh only checks changed memberships once and respects logout',
    () async {
      store.values['trchat.session'] = jsonEncode({
        'queue': 'test',
        'server': 'https://example.invalid',
        'user': '1',
        'token': 'sample',
      });
      store.values['alerts.queue.test'] = const AlertSettings(
        mode: AlertMode.system,
      ).encode();
      store.values['progress.queue.test'] = jsonEncode({'m2': 1, 'old': 1});
      api.rows[1] = summary(
        id: '2',
        membership: 'm2',
        group: false,
        title: '林夏',
        unread: 1,
        latest: 2,
        last: sample(2),
      );
      Future<bool> refresh() =>
          refreshMessages(store, device, createApi: (_, [_]) => api);
      expect(await refresh(), isTrue);
      expect(await refresh(), isTrue);
      expect(device.shown, hasLength(1));
      expect(device.badges.last, 2);
      api.rows[1]['unreadCount'] = '0';
      expect(await refresh(), isTrue);
      expect(device.badges.last, 1);
      final writes = device.badges.length;
      store.values.remove('trchat.session');
      expect(await refresh(), isTrue);
      expect(device.badges, hasLength(writes));
      expect(device.shown, hasLength(1));
    },
  );
}
