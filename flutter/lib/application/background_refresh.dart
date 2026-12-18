import 'dart:convert';

import '../data/chat_api.dart';
import '../data/device_notifications.dart';
import '../data/device_store.dart';
import '../domain/alerts.dart';
import '../domain/models.dart';
import '../domain/network_settings.dart';

/// Run a bounded check without opening the foreground SQLite connection,
/// updating read receipts or starting another WebSocket.
Future<bool> refreshMessages(
  DeviceStore store,
  NotificationDevice device, {
  ChatApi Function(Uri server, [String? token])? createApi,
}) async {
  const sessionKey = 'trchat.session';
  final raw = await store.read(sessionKey);
  if (raw == null) return true;
  final session = jsonDecode(raw) as Json;
  final account = 'queue.${session['queue']}';
  final settingsKey = 'alerts.$account';
  final saved = await store.read(settingsKey);
  final settings = AlertSettings.decode(saved);
  if (!settings.refreshOnIOS) return true;
  final key = 'progress.$account';
  final previous = await store.read(key);
  final progress = jsonDecode(previous ?? '{}') as Json;
  final server = parseServer(session['server']);
  final config = await store.read(NetworkSettings.storageKey);
  final network = config == null ? null : NetworkSettings.decode(config);
  final matches = network?.server == server;
  final proxy = matches ? network?.proxy : null;
  final api =
      createApi?.call(server, session['token']) ??
      ChatApi(
        server,
        session['token'],
        proxy,
        matches && network!.ignoreCertificate,
      );
  try {
    final me = await api.identity();
    if (me.id != session['user']) return false;
    final rows = await api.list(progress: true);
    final ids = <String>[];
    final next = <String, int>{};
    final unread = <String, int>{};
    for (final row in rows) {
      final String membership = row['membershipId'];
      final seq = int.parse(row['latestSeq']);
      next[membership] = seq;
      final count = int.parse(row['unreadCount']);
      if (row['readOnly'] == true || count <= 0) continue;
      unread[membership] = count;
      if (progress[membership] != null && seq > progress[membership]) {
        ids.add(row['conversationId']);
      }
    }
    for (var i = 0; i < ids.length; i += 100) {
      final rooms = await api.list(ids: ids.skip(i).take(100).toList());
      for (final data in rooms) {
        final room = Conversation.fromJson(data);
        final m = room.last;
        if (m == null ||
            !progress.containsKey(room.membership) ||
            m.seq <= progress[room.membership] ||
            room.unread == 0) {
          continue;
        }
        final alert = MessageAlert.create(settings, account, me, room, m);
        if (alert == null) continue;
        if (await store.read(sessionKey) != raw ||
            await store.read(settingsKey) != saved) {
          return true;
        }
        await device.show(alert, silent: settings.mode == AlertMode.silent);
        next[room.membership] = m.seq;
      }
    }
    if (await store.read(key) == previous &&
        await store.read(sessionKey) == raw &&
        await store.read(settingsKey) == saved) {
      // A receipt from another device can change the count without a new message.
      try {
        await device.badge(unread);
      } on Exception {
        // Badge permission is independent of alerts.
      }
      await store.write(key, jsonEncode(next));
    }
    return true;
  } finally {
    api.close();
  }
}
