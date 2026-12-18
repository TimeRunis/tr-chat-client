import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;

import '../data/chat_repository.dart';
import '../data/device_notifications.dart';
import '../domain/alerts.dart';
import '../domain/models.dart';
import '../domain/timeline.dart';
import 'download_notifications.dart';

class MessageAlerts {
  MessageAlerts(this.repo, this.device, this.changed, {bool? android})
    : _android = android ?? Platform.isAndroid {
    device.onOpen = open;
  }
  final bool _android;
  final ChatRepository repo;

  bool _needsPermission(AlertSettings value) =>
      value.mode.external ||
      (_android && value.mode == AlertMode.inApp && value.keepConnected);
  static const _denied = '系统通知未获授权，请在系统设置中允许 TR Chat 发送通知';
  static const _serviceError = '后台连接启动失败，请允许应用后台运行并检查省电设置';
  final NotificationDevice device;
  final void Function() changed;
  String get account => repo.outbox.key;
  String get key => 'alerts.$account';
  AlertSettings settings = const AlertSettings();
  String? warning;
  MessageAlert? banner;
  String? _open;
  DownloadNotifications? _downloads;
  String get _downloadsTarget => jsonEncode([account, 'downloads']);

  bool takeDownloadsOpen() {
    if (_open != _downloadsTarget) return false;
    _open = null;
    return true;
  }

  bool _authorized = false, _background = false;
  // Background sockets run independently of notification permissions.
  bool get canRun => settings.keepConnected && !Platform.isIOS;
  final _latest = <String, int>{};
  final _displayed = <String, String>{};
  Map<String, int>? _badge;
  Future<void> _badgeWrite = Future.value();

  // Use the same server unread counters as the conversation cards. A received
  // message alone cannot tell us the count (replay, self, or another device).
  void syncBadge({bool force = false}) {
    if (repo.closed || _stopping != null) return;
    if (!repo.loaded && repo.rooms.isEmpty && _authorized) return;
    final next = <String, int>{
      if (_authorized && settings.mode != AlertMode.off)
        for (final t in repo.rooms.values)
          if (!t.room.readOnly && t.room.unread > 0)
            MessageAlert.route(account, t.room): t.room.unread,
    };
    if (!force && mapEquals(next, _badge)) return;
    _badge = next;
    _badgeWrite = _badgeWrite.then((_) async {
      if (repo.closed || _badge != next || _stopping != null) return;
      try {
        await device.badge(next);
      } on Exception {
        if (_badge == next) _badge = null;
      }
    });
  }

  void open(String target) {
    if (repo.closed) return;
    _open = target;
    changed();
  }

  String? takeOpen() {
    final route = _open;
    if (route == null) return null;
    for (final t in repo.rooms.values) {
      if (MessageAlert.route(account, t.room) == route) {
        _open = null;
        return t.room.id;
      }
    }
    if (repo.loaded) _open = null;
    return null;
  }

  Future<void> restore() async {
    try {
      final store = repo.outbox.store;
      final saved = await store.read(key);
      settings = AlertSettings.decode(saved);
      await _configure(settings, request: saved == null, restoring: true);
      if (saved == null && !repo.closed) {
        // Remember the first prompt even if permission was declined.
        await store.write(key, settings.encode());
      }
    } catch (_) {
      warning = '无法启用系统通知，应用运行时会继续尝试连接';
    }
    final queue = repo.cache?.downloads;
    if (_android && queue != null && !repo.closed && _stopping == null) {
      _downloads ??= DownloadNotifications(
        queue,
        (summary) => device.downloads(_downloadsTarget, summary),
      )..start();
    }
  }

  Future<void> resume() async {
    _badge = null;
    if (_android && _needsPermission(settings)) {
      final current = settings;
      try {
        final enabled = await device.authorize(request: false);
        if (repo.closed || current != settings) return;
        _authorized = enabled;
        warning = enabled ? null : _denied;
        // Android may stop the foreground service while the activity survives.
        if (current.keepConnected) {
          await device.background(true);
          if (repo.closed || !settings.keepConnected) {
            await device.background(false);
            return;
          }
          _background = true;
        }
      } catch (_) {
        warning = _serviceError;
      }
      if (!repo.closed) changed();
      return;
    }
    if (!_background || !Platform.isIOS) return;
    try {
      final raw = await repo.outbox.store.read('progress.$account');
      if (raw == null || repo.closed) return;
      final progress = Map<String, int>.from(jsonDecode(raw));
      for (final entry in progress.entries) {
        if ((_latest[entry.key] ?? 0) < entry.value) {
          _latest[entry.key] = entry.value;
        }
      }
    } catch (_) {
      // Continue normal foreground synchronization without a checkpoint.
    }
  }

  Future<void> _configure(
    AlertSettings next, {
    required bool request,
    bool restoring = false,
  }) async {
    final authorized =
        _needsPermission(next) && await device.authorize(request: request);
    if (repo.closed) return;
    final denied = _needsPermission(next) && !authorized;
    if (denied && request && !restoring) {
      warning = _denied;
      return;
    }
    if (_authorized &&
        (!next.mode.external ||
            settings.preview != next.preview ||
            settings.groups != next.groups ||
            settings.direct != next.direct)) {
      await device.clear();
    }
    final run = Platform.isIOS
        ? next.refreshOnIOS && authorized
        : next.keepConnected;
    var running = run;
    if (_background != run) {
      try {
        await device.background(run);
      } catch (_) {
        // A failed service start must not disable ordinary notifications.
        if (!restoring || !run || !_android) rethrow;
        running = false;
      }
    }
    if (repo.closed) {
      if (run) await device.background(false);
      return;
    }
    _authorized = authorized;
    _background = running;
    settings = next;
    syncBadge(force: true);
    banner = null;
    _displayed.clear();
    warning = denied
        ? _denied
        : running != run
        ? _serviceError
        : null;
    changed();
  }

  void closeBanner(MessageAlert alert) {
    if (repo.closed || banner != alert) return;
    banner = null;
    changed();
  }

  Future<bool> save(AlertSettings next) async {
    final old = settings;
    try {
      await _configure(next, request: true);
      if (warning != null || repo.closed) return false;
      await repo.outbox.store.write(key, next.encode());
      return true;
    } catch (_) {
      if (!repo.closed && settings == next) {
        try {
          await _configure(old, request: false);
        } catch (_) {
          // Keep the last successfully applied device state in the UI.
        }
      }
      warning = '保存通知设置失败，请检查通知权限和后台运行权限';
      return false;
    } finally {
      if (!repo.closed) changed();
    }
  }

  void receive(
    Timeline t,
    Message message, {
    required bool foreground,
    required bool viewing,
  }) {
    final room = t.room;
    if (repo.closed || message.seq <= (_latest[room.membership] ?? 0)) return;
    _latest[room.membership] = message.seq;
    if (viewing || (!foreground && !canRun)) return;
    final alert = MessageAlert.create(
      settings,
      account,
      repo.me,
      room,
      message,
      sender: t.members.where((p) => p.id == message.sender).firstOrNull?.name,
    );
    if (alert == null) return;
    _displayed[room.membership] = message.id;
    if (_authorized && (!foreground || settings.mode.external)) {
      unawaited(
        device
            .show(
              alert,
              silent: settings.mode == AlertMode.silent,
              unread: message.seq > room.latest ? room.unread + 1 : room.unread,
            )
            .catchError((Object _) {
              if (repo.closed) return;
              warning = '系统通知发送失败，请检查通知权限';
              changed();
            }),
      );
    } else if (foreground) {
      banner = alert;
    }
  }

  // Reconcile gaps once after a disconnect. Never announce initial history.
  void reconcile({required bool foreground, required Timeline? visible}) {
    final current = <String>{};
    for (final t in repo.rooms.values) {
      final room = t.room;
      current.add(room.membership);
      final previous = _latest[room.membership];
      final last = room.last;
      if (previous != null &&
          last != null &&
          last.seq > previous &&
          room.unread > 0) {
        receive(t, last, foreground: foreground, viewing: t == visible);
      }
      if (previous == null || previous < room.latest) {
        _latest[room.membership] = room.latest;
      }
    }
    _latest.removeWhere((id, _) => !current.contains(id));
    _displayed.removeWhere((id, _) => !current.contains(id));
    syncBadge();
  }

  void invalidate(Conversation room, Message message) {
    if (_displayed[room.membership] == message.id) dismiss(room);
  }

  void dismiss(Conversation room) {
    _displayed.remove(room.membership);
    final target = MessageAlert.route(account, room);
    if (banner?.target == target) banner = null;
    if (_authorized) {
      unawaited(device.dismiss(target).catchError((Object _) {}));
    }
  }

  Future<void> checkpoint() async {
    if (!_background || !Platform.isIOS || !repo.loaded) return;
    try {
      await repo.outbox.store.write('progress.$account', jsonEncode(_latest));
    } catch (_) {
      // iOS can lock keychain access while the app goes to sleep.
    }
  }

  Future<void>? _stopping;
  Future<void> stop() => _stopping ??= _stop();
  Future<void> _stop() async {
    device.onOpen = null;
    final done = _downloads?.stop();
    try {
      if (_background) await device.background(false);
      if (done != null) await done;
      if (_authorized) await device.clear();
    } catch (_) {
      // Closing the app cannot depend on a platform plugin responding.
    }
    await _badgeWrite;
    try {
      await device.badge(const {});
    } on Exception {
      // Unavailable badge APIs must not prevent notification cleanup.
    }
  }
}
