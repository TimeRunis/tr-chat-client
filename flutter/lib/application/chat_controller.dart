import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import '../data/chat_api.dart';
import '../data/sticker_store.dart';
import '../data/chat_repository.dart';
import '../data/device_notifications.dart';
import '../data/live_connection.dart';
import '../domain/models.dart';
import '../domain/network_settings.dart';
import '../domain/offline_download.dart';
import '../domain/x_post.dart';
import '../domain/timeline.dart';
import 'offline_downloads.dart';
import 'uploads.dart';
import 'message_alerts.dart';
import 'appearance.dart';
import 'performance.dart';
import 'update_schedule.dart';

class ChatController extends ChangeNotifier {
  ChatController(
    this.repo,
    this.onExpired, {
    bool restoreLocal = false,
    NotificationDevice? notificationDevice,
    this.onPasswordChanged,
  }) : _localOnly = restoreLocal {
    alerts = MessageAlerts(
      repo,
      notificationDevice ?? DeviceNotifications(),
      _notify,
    );
    repo.onChange = alerts.invalidate;
    repo.cache?.localOnly = restoreLocal;
    repo.cache?.onError = _handle;
    repo.cache?.messages.onFailure = () => notice = '无法读写本机聊天记录，将通过服务器同步';
    repo.cache?.workspace.onFailure = () => notice = '无法读写本机会话列表';
  }
  final Future<void> Function(String password)? onPasswordChanged;
  bool _localOnly;
  late final MessageAlerts alerts;
  late final stickers = StickerStore(repo.outbox.key, repo.api);
  Future<Sticker> addSticker(String fileId) =>
      _action(() => repo.api.addSticker(fileId));
  late final appearance = Appearance(repo.outbox);
  late final performance = PerformanceSettings(repo.outbox);
  late final updates = UpdateSchedule(
    repo.outbox.store,
    network: () => NetworkSettings(
      repo.api.server,
      proxy: repo.api.proxy,
      ignoreCertificate: repo.api.ignoreCertificate,
    ),
  );
  bool get _connectedInBackground => foreground || alerts.canRun;
  bool get localOnly => _localOnly;
  bool canSend(Timeline t) => !localOnly && repo.live(t);
  bool offline = false;
  Timer? _reconnect;
  static const disconnected = '无法连接到服务器';

  void _useLocal() {
    if (closed) return;
    _localOnly = true;
    repo.cache?.localOnly = true;
    offline = true;
    error = null;
    _read?.cancel();
    final t = active;
    if (t != null) repo.localHistory(t);
    if (live.state != ConnectionState.paused) live.pause();
    if (_connectedInBackground && _reconnect?.isActive != true) {
      _reconnect = Timer(const Duration(seconds: 10), sync);
    }
    _notify();
  }

  final ChatRepository repo;
  late final uploads = Uploads(repo, _notify);
  late final offlineDownloads = OfflineDownloads(repo.api, onError: _handle);
  Future<XPost> resolveXPost(String url) =>
      _action(() => repo.api.resolveXPost(url));
  Future<OfflineDownload> queueXMedia(
    Timeline timeline,
    String url, {
    String? name,
  }) => _action(() => offlineDownloads.submit(timeline.room, url, name: name));
  Future<void> changePassword(String current, String next) async {
    await _action(() => repo.api.changePassword(current, next));
    try {
      await onPasswordChanged?.call(next);
    } on Exception {
      notice = '密码已修改，但本机保存的登录密码未能更新，请重新保存';
      _notify();
    }
  }

  final VoidCallback onExpired;
  late final live = LiveConnection(repo.api, _event, _connectionChanged, sync);
  final _presence = <String, bool>{};
  final _changed = <String, int>{};
  int _revision = 0, _connectionStart = 0;
  int joinRevision = 0;
  final groupsAwaitingReview = <String>{};

  void _connectionChanged() {
    if (live.state != ConnectionState.online) {
      _connectionStart = ++_revision;
      _presence.clear();
      _changed.clear();
    }
    _notify();
  }

  bool isOnline(String id) =>
      !localOnly &&
      live.state == ConnectionState.online &&
      (id == me.id || _presence[id] == true);

  void _snapshot(Iterable<Person> people, int started) {
    if (live.state != ConnectionState.online ||
        closed ||
        started < _connectionStart) {
      return;
    }
    for (final p in people) {
      if ((_changed[p.id] ?? 0) <= started && p.online != null) {
        _changed[p.id] = started;
        _presence[p.id] = p.online!;
      }
    }
  }

  // Old messages can outlive a shared membership. Do not keep a green dot
  // after the last known group or private chat with its sender disappears.
  void _forgetFormerMembers() {
    if (_presence.isEmpty) return;
    final known = <String>{
      for (final room in repo.rooms.values) ...[
        if (!room.room.readOnly) ?room.room.peer?.id,
        for (final person in room.members) person.id,
      ],
    };
    _presence.removeWhere((id, _) => !known.contains(id));
    _changed.removeWhere((id, _) => !known.contains(id));
  }

  Person get me => repo.me;
  List<Invitation> inbox = [];
  String? inboxError;
  bool loadingInbox = false;
  int _inboxRevision = 0;
  final sentInvitations = <String, String>{};
  String? notice;

  void clearNotice(String text) {
    if (notice != text || closed) return;
    notice = null;
    _notify();
  }

  final inboxNotices = <String>[];
  void _inboxNotice(String text) {
    inboxNotices.insert(0, text);
    if (inboxNotices.length > 50) inboxNotices.removeLast();
    notice = text;
  }

  int get inboxCount =>
      inbox.where((i) => i.state == 'pending').length +
      groupsAwaitingReview
          .where((id) => repo.rooms[id]?.room.canManage == true)
          .length;

  Iterable<Timeline> get managedGroups => repo.rooms.values.where(
    (t) => t.room.group && t.room.canManage && !t.room.openJoin,
  );

  Future<void> _refreshReviews(int revision) async {
    for (final group in managedGroups.toList()) {
      if (closed || localOnly || revision != _inboxRevision) return;
      await refreshReviewBadge(group);
    }
  }

  Future<void> refreshInbox({bool reviews = false}) async {
    if (closed || localOnly) return;
    loadingInbox = true;
    final revision = ++_inboxRevision;
    if (reviews) unawaited(_refreshReviews(revision));
    try {
      final next = await repo.api.invitations();
      if (closed || revision != _inboxRevision) return;
      inbox = next;
      inboxError = null;
    } on ChatError catch (e) {
      if (closed || revision != _inboxRevision) return;
      if (e.status == 401) onExpired();
      inboxError = e.message;
    } finally {
      if (revision == _inboxRevision) {
        loadingInbox = false;
        _notify();
      }
    }
  }

  Future<void> decide(Invitation item, bool accept) async {
    try {
      final result = await _action(() => repo.api.decide(item.id, accept));
      if (closed) return;
      _inboxRevision++;
      inbox = inbox.where((i) => i.id != item.id).toList();
      _notify();
      if (result.state == 'accepted') {
        final rows = await _action(() => repo.api.list(ids: [item.roomId]));
        if (closed) return;
        final row = rows
            .where((r) => r['conversationId'] == item.roomId)
            .firstOrNull;
        if (row != null) {
          repo.insert(Conversation.fromJson(row));
          select(item.roomId);
        }
      }
    } finally {
      if (!closed) {
        unawaited(refreshInbox());
        _schedule(full: true);
      }
    }
  }

  Future<void> updateProfile([String? name]) async {
    if (name != null &&
        (name.trim().isEmpty ||
            utf8.encode(name.trim()).length > 256 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(name.trim()))) {
      throw const ChatError('请输入有效昵称，最多 256 个 UTF-8 字节', 400);
    }
    final person = await _action(
      () => name == null
          ? repo.api.identity()
          : repo.api.renameProfile(name.trim()),
    );
    if (closed || person.id != me.id) return;
    _remember(person);
    _notify();
  }

  Future<void> changeAvatar(Uint8List? data) async {
    final user = await _action(
      () => data == null
          ? repo.api.deleteAvatar()
          : repo.api.files.uploadAvatar(data),
    );
    if (closed || user.id != me.id) return;
    _remember(user);
    _notify();
  }

  Future<void> changeGroupAvatar(Timeline t, Uint8List? data) async {
    final room = t.room;
    if (!repo.owns(t) || !room.group) throw const ChatError('群聊已失效', 403);
    if (!room.canManage) throw const ChatError('只有群主和管理员可以修改群头像', 403);
    final updated = await _action(
      () => data == null
          ? repo.api.deleteGroupAvatar(room)
          : repo.api.files.uploadGroupAvatar(room, data),
    );
    if (!repo.owns(t)) return;
    if (!updated.group ||
        updated.id != room.id ||
        updated.membership != room.membership) {
      throw const ChatError('群聊身份已变更，请重新打开群聊', 409);
    }
    // An overlapping sync may have newer messages, roles or another avatar.
    if (!identical(t.room, room) || updated.latest < room.latest) {
      _schedule(full: true);
      return;
    }
    repo.insert(updated);
    _notify();
  }

  Future<Uint8List> avatar(String url) => _action(() async {
    if (repo.cache != null) return repo.cache!.avatar(url);
    if (localOnly) throw const ChatError(disconnected, 409);
    return repo.api.files.avatar(url);
  }, cached: true);

  void _remember(Person person) {
    repo.me = person;
    repo.cache?.workspace.saveProfile(person);
    repo.accounts?.updateName(person).catchError((Object _) {
      if (!closed) notice = '无法更新缓存管理中的账号名称';
    });
  }

  String? _selected, error;
  Timeline? get active => repo.rooms[_selected];
  bool foreground = true, syncing = false, _again = false, _full = false;
  Timer? _debounce, _read;
  bool get closed => repo.closed;
  void _notify() {
    uploads.reconcile();
    if (!closed) notifyListeners();
  }

  void start() {
    if (closed || !_connectedInBackground) return;
    if (!localOnly && live.state != ConnectionState.online) live.start();
    sync();
  }

  void networkAvailable() {
    if (closed || !_connectedInBackground) return;
    _reconnect?.cancel();
    live.pause();
    start();
  }

  void visibility(bool visible) {
    if (foreground == visible || closed) return;
    foreground = visible;
    if (visible) {
      if (Platform.isIOS) {
        unawaited(alerts.resume().then((_) => start()));
      } else {
        if (Platform.isAndroid) unawaited(alerts.resume());
        start();
      }
    } else {
      alerts.banner = null;
      unawaited(alerts.checkpoint());
      if (!alerts.canRun) {
        _reconnect?.cancel();
        live.pause();
      }
      _read?.cancel();
    }
    _notify();
  }

  void stop() {
    if (closed) return;
    repo.closed = true;
    unawaited(alerts.stop());
    unawaited(repo.cache?.close());
    uploads.reconcile();
    live.pause();
    _read?.cancel();
    _debounce?.cancel();
    _reconnect?.cancel();
  }

  @override
  void dispose() {
    stop();
    offlineDownloads.dispose();
    appearance.dispose();
    performance.dispose();
    repo.api.close();
    super.dispose();
  }

  void _handle(Object e) {
    if (closed) return;
    if (e is IOException ||
        e is TimeoutException ||
        (e is ChatError && e.status == 0)) {
      _useLocal();
      return;
    }
    if (e is! ChatError) return;
    if (e.status == 401) {
      onExpired();
    }
    if (e.status == 403 || e.status == 404) _schedule(full: true);
  }

  Future<T> _action<T>(Future<T> Function() run, {bool cached = false}) async {
    if (localOnly && !cached) throw const ChatError(disconnected);
    try {
      return await run();
    } on ChatError catch (e) {
      if (e.status == 401 || e.status == 403 || e.status == 0) _handle(e);
      rethrow;
    }
  }

  Future<Person> lookup(String value) => _action(() async {
    final id = value.trim();
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(id) || int.tryParse(id) == null) {
      throw const ChatError('请填写有效的数字用户 ID', 400);
    }
    if (id == me.id) throw const ChatError('请填写其他人的用户 ID', 400);
    return repo.api.lookup(id);
  });
  Future<GroupInfo> findGroup(String id) => _action(() async {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(id) || int.tryParse(id) == null) {
      throw const ChatError('请填写有效的数字群 ID', 400);
    }
    return repo.api.findGroup(id);
  });

  String _joinNote(String value) {
    final text = value.trim();
    if (text.runes.length > 256 ||
        RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(text)) {
      throw const ChatError('留言和备注最多 256 个字符，不能包含控制字符', 400);
    }
    return text;
  }

  Future<void> openJoinedGroup(String id, [String? membership]) =>
      _action(() async {
        final rows = await repo.api.list(ids: [id]);
        if (closed) return;
        final room = rows
            .map(Conversation.fromJson)
            .where(
              (r) =>
                  r.group &&
                  r.id == id &&
                  (membership == null || r.membership == membership),
            )
            .firstOrNull;
        if (room == null) throw const ChatError('群聊身份已变化，请重新查找', 409);
        repo.insert(room);
        select(id);
      });

  Future<JoinRequest> joinGroup(
    GroupInfo group,
    String requestId,
    String message,
  ) => _action(() async {
    final result = await repo.api.joinGroup(
      group.id,
      requestId,
      _joinNote(message),
    );
    if (!closed) {
      joinRevision++;
      _notify();
      if (result.membership != null && result.state == 'approved') {
        _schedule(full: true);
        await openJoinedGroup(group.id, result.membership);
      }
    }
    return result;
  });

  Future<List<JoinRequest>> joinRequests([Timeline? t]) => _action(() async {
    if (t != null && (!repo.owns(t) || !t.room.canManage)) {
      throw const ChatError('当前无审批权限', 403);
    }
    final revision = joinRevision;
    final items = await repo.api.joinRequests(t?.room.id);
    if (t != null &&
        repo.owns(t) &&
        t.room.canManage &&
        revision == joinRevision) {
      if (items.isEmpty) {
        groupsAwaitingReview.remove(t.room.id);
      } else {
        groupsAwaitingReview.add(t.room.id);
      }
      _notify();
    }
    return items;
  });

  Future<void> refreshReviewBadge(Timeline t) async {
    if (!repo.owns(t) || !t.room.canManage || localOnly) return;
    try {
      await joinRequests(t);
    } on ChatError {
      // The review dialog provides the error and a manual retry.
    }
  }

  Future<void> review(
    Timeline t,
    JoinRequest item,
    bool approve,
    String remark,
  ) => _action(() async {
    if (!repo.owns(t) || !t.room.canManage || t.room.id != item.groupId) {
      throw const ChatError('当前无审批权限', 403);
    }
    final note = _joinNote(remark);
    await repo.api.edit(t.room, 'PUT', '/join-requests/${item.id}', {
      'decision': approve ? 'approve' : 'reject',
      if (note.isNotEmpty) 'remark': note,
    });
    joinRevision++;
    _notify();
    _schedule(full: true);
  });

  Future<void> setJoinPolicy(Timeline t, bool open) => _edit(
    t,
    'PUT',
    '/join-policy',
    {'joinPolicy': open ? 'open' : 'approval'},
  );

  Future<Invitation?> create({
    required String requestId,
    String? peer,
    String? title,
    HistoryPolicy historyPolicy = allHistory,
    bool openJoin = false,
    List<String> members = const [],
  }) => _action(() async {
    final started = ++_revision;
    final room = await repo.api.create(
      requestId: requestId,
      peer: peer,
      title: title,
      historyPolicy: historyPolicy,
      openJoin: openJoin,
      members: members,
    );
    if (closed) return null;
    if (room is Invitation) {
      if (room.state == 'pending' && room.invitee != me.id && peer != null) {
        sentInvitations[room.id] = peer;
      }
      unawaited(refreshInbox());
      return room;
    }
    room as Conversation;
    if (peer != null) sentInvitations.removeWhere((_, id) => id == peer);
    repo.insert(room);
    if (room.peer case final person?) _snapshot([person], started);
    select(room.id);
    _schedule();
    return null;
  });

  Future<void> _edit(Timeline t, String method, String suffix, [Json? body]) =>
      _action(() async {
        if (!repo.owns(t)) throw const ChatError('此会话已失效', 403);
        await repo.api.edit(t.room, method, suffix, body);
        if ((method == 'DELETE' && suffix.isEmpty) || suffix == '/leave') {
          await repo.forget(t.room.id, t.room.membership);
          _notify();
        }
        await sync(full: true);
      });
  Future<void> rename(Timeline t, String title) =>
      _edit(t, 'PATCH', '', {'title': title});
  Future<void> invite(Timeline t, String uid) =>
      _edit(t, 'POST', '/invitations', {'userId': uid});
  Future<void> setHistory(Timeline t, HistoryPolicy policy) =>
      _edit(t, 'PUT', '/history-policy', {'historyPolicy': policy.toJson()});
  Future<GroupFilePage> groupFiles(
    Timeline t,
    FileCategory category,
    String? cursor,
  ) => _action(() async {
    if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
    if (localOnly || !t.room.group) return repo.localFiles(t, category, cursor);
    final GroupFilePage page;
    try {
      page = await repo.api.groupFiles(t.room.id, category, cursor);
    } on ChatError catch (e) {
      if (e.status != 0 && e.status < 500) rethrow;
      _useLocal();
      return repo.localFiles(t, category, null);
    }
    if (!repo.owns(t)) throw const ChatError('群聊已失效', 403);
    final items = page.items
        .where(
          (item) =>
              item.roomId == t.room.id &&
              item.seq >= t.room.visibleFrom &&
              !t.isRecalled(item.messageId),
        )
        .map(t.latestFile)
        .toList();
    repo.cache?.workspace.indexFiles(t.room, items);
    return (items: items, next: page.next);
  }, cached: true);
  Future<void> setAdmin(Timeline t, Person p) => _edit(
    t,
    'PUT',
    '/members/${p.id}/role',
    {'role': p.role == 'admin' ? 'member' : 'admin'},
  );
  Future<void> remove(Timeline t, String uid) =>
      _edit(t, 'DELETE', '/members/$uid');
  Future<void> leave(Timeline t) =>
      t.room.owner ? _edit(t, 'DELETE', '') : _edit(t, 'POST', '/leave');

  Future<void> deleteDirect(Timeline t) => _action(() async {
    if (!repo.owns(t) || t.room.group) throw const ChatError('私聊已失效', 403);
    final room = t.room;
    await repo.api.deleteDirect(room);
    if (closed) return;
    // The socket event can arrive before the response, even after a re-add.
    if (repo.owns(t)) _forget(room.id, room.membership);
    _schedule(full: true);
  });

  void _forget(String id, String membership) {
    final t = repo.rooms[id];
    if (t == null || t.room.membership != membership) return;
    if (active == t) {
      _read?.cancel();
      _selected = null;
    }
    alerts.dismiss(t.room);
    if (!t.room.group) {
      sentInvitations.removeWhere((_, peer) => peer == t.room.peer?.id);
      inbox = inbox.where((i) => i.roomId != id).toList();
    }
    repo.forget(id, membership).catchError(_storageError);
    alerts.syncBadge();
    _forgetFormerMembers();
    _notify();
  }

  void _readOnly(Timeline t) {
    if (!repo.live(t) || t.room.group) return;
    alerts.dismiss(t.room);
    repo.makeReadOnly(t).catchError(_storageError);
    alerts.syncBadge();
    if (active == t) repo.localHistory(t);
    _forgetFormerMembers();
    _notify();
  }

  void _schedule({bool full = false}) {
    _full |= full;
    if (_debounce?.isActive == true || closed) return;
    _debounce = Timer(const Duration(milliseconds: 180), sync);
  }

  Future<void> sync({bool full = false}) async {
    _full |= full;
    if (syncing) {
      _again = true;
      return;
    }
    if (closed || !_connectedInBackground) return;
    syncing = true;
    _notify();
    try {
      final recovering = localOnly;
      final detailed = _full || recovering;
      _full = false;
      final reloadInbox =
          detailed || !repo.loaded || live.state != ConnectionState.online;
      if (recovering) {
        final user = await repo.api.identity();
        if (closed) return;
        if (user.id != me.id) {
          onExpired();
          return;
        }
        _remember(user);
      }
      final started = ++_revision;
      final initial = !repo.loaded;
      await repo.refresh(full: detailed);
      if (closed) return;
      for (final t in repo.rooms.values) {
        if (t != active) {
          t.mentions.discardRead(t.room.read);
          t.replies.discardRead(t.room.read);
        }
        if (!t.room.group && !t.room.readOnly) {
          sentInvitations.removeWhere((_, id) => id == t.room.peer?.id);
        }
      }
      _forgetFormerMembers();
      alerts.reconcile(foreground: foreground, visible: viewing);
      if (detailed || initial) {
        _snapshot(
          repo.rooms.values
              .where((t) => !t.room.readOnly)
              .map((t) => t.room.peer)
              .whereType<Person>(),
          started,
        );
        groupsAwaitingReview.removeWhere(
          (id) => repo.rooms[id]?.room.canManage != true,
        );
        joinRevision++;
      }
      if (recovering) {
        _reconnect?.cancel();
        _localOnly = false;
        repo.cache?.localOnly = false;
        offline = false;
        if (_connectedInBackground) live.start();
      }
      if (reloadInbox) unawaited(refreshInbox(reviews: initial || recovering));
      unawaited(_scanMentions());
      error = null;
      final t = active;
      if (t == null) {
        _selected = null;
      } else if (foreground) {
        if (t.room.readOnly
            ? !t.showingLocal
            : !t.initialized || t.showingLocal || t.synced < t.latest) {
          await load(t);
        }
        if (t.room.group && (detailed || t.members.isEmpty)) await roster(t);
      }
    } catch (e) {
      if (e is ChatError && e.status == 401) {
        _handle(e);
      } else if (localOnly ||
          e is IOException ||
          e is TimeoutException ||
          (e is ChatError && (e.status == 0 || e.status >= 500))) {
        _useLocal();
      } else {
        _handle(e);
        error = e is ChatError ? e.message : '无法同步会话，请重试';
      }
    } finally {
      syncing = false;
      _notify();
      if (_again) {
        _again = false;
        _schedule();
      }
    }
  }

  bool _scanning = false;
  Future<void> _scanMentions() async {
    if (_scanning) return;
    _scanning = true;
    try {
      for (final t in [
        ?active,
        ...repo.rooms.values.where((t) => t != active),
      ]) {
        if (closed || localOnly) break;
        final mentionsDone =
            !t.room.group || t.mentions.scannedThrough >= t.room.latest;
        final repliesDone = t.replies.scannedThrough >= t.room.latest;
        if (t.room.unread == 0 || (mentionsDone && repliesDone)) {
          continue;
        }
        try {
          await repo.scanMentions(t);
        } on Exception {
          // A failed history page can be retried on the next sync.
        }
        if (repo.owns(t)) _notify();
      }
    } finally {
      _scanning = false;
    }
  }

  void select(String? id) {
    _read?.cancel();
    final previous = active;
    if (id != _selected && previous != null) {
      previous.mentions.discardRead(previous.room.read);
      previous.replies.discardRead(previous.room.read);
      previous.showLatest();
    }
    _selected = id;
    _covered = false;
    final t = active;
    _notify();
    if (t != null) {
      if (foreground) alerts.dismiss(t.room);
      load(t);
      if (t.room.group) roster(t);
    }
  }

  Future<void> roster(Timeline t) async {
    if (localOnly) return;
    try {
      final started = ++_revision;
      await repo.roster(t);
      if (repo.owns(t)) {
        _snapshot(t.members, started);
        _forgetFormerMembers();
      }
    } catch (e) {
      _handle(e);
      if (!localOnly) error = '无法加载群成员';
    }
    _notify();
  }

  Future<bool> locate(
    Timeline t,
    String id,
    int seq, {
    required bool Function() current,
  }) async {
    if (!current() || seq < t.room.localFrom || t.isRecalled(id)) return false;
    bool matches(Message? m) => m != null && m.id == id && !m.recalled;
    if (t.displayedAt(seq) case final m?) return matches(m);
    if (t.inLatest(seq)) {
      if (!matches(t.knownAt(seq))) return false;
      t.showLatest();
    } else {
      final page = await _action(
        () => repo.around(t, seq, local: localOnly || t.room.readOnly),
        cached: true,
      );
      if (!current() || !repo.owns(t) || seq < t.room.localFrom) return false;
      final target = page.where((m) => m.seq == seq).firstOrNull;
      if (target == null || !matches(t.applyVersion(target))) return false;
      t.showHistory(page, focus: seq);
    }
    t.error = null;
    _notify();
    return true;
  }

  Future<Message?> locateAt(
    Timeline t,
    int seq, {
    required bool Function() current,
  }) async {
    if (!current() ||
        seq < t.room.localFrom ||
        seq > (t.latest > t.synced ? t.latest : t.synced)) {
      return null;
    }
    var target = t.displayedAt(seq);
    if (target == null) {
      final page = await _action(
        () => repo.around(t, seq, local: localOnly || t.room.readOnly),
        cached: true,
      );
      if (!current() || !repo.owns(t) || seq < t.room.localFrom) return null;
      target = page.where((message) => message.seq == seq).firstOrNull;
      if (target == null) return null;
      t.showHistory(page, focus: seq);
    }
    target = t.latestVersion(target);
    if (target.recalled || !current() || !repo.owns(t)) return null;
    t.error = null;
    _notify();
    return target;
  }

  Future<void> load(
    Timeline t, {
    bool older = false,
    bool newer = false,
  }) async {
    if (newer && !t.hasNewer) return;
    final extend = t.hasNewer && (older || newer);
    if (!extend && (localOnly || t.room.readOnly)) {
      repo.localHistory(t, older: older);
      _notify();
      return;
    }
    if (t.loading || t.busyOlder) {
      if (!older) _again = true;
      return;
    }
    t.loading = !older && !newer;
    t.busyOlder = older || newer;
    t.retryOlder = older;
    t.retryNewer = newer;
    t.error = null;
    _notify();
    try {
      if (extend) {
        await repo.extendHistory(
          t,
          newer: newer,
          local: localOnly || t.room.readOnly,
        );
      } else {
        await repo.history(
          t,
          older: older && !t.showingLocal,
          onCached: _notify,
        );
        if (canSend(t)) t.resumeLive();
      }
    } catch (e) {
      if (!repo.live(t)) return;
      _handle(e);
      if (localOnly) {
        repo.localHistory(t, older: older);
      } else {
        t.error = e is ChatError ? e.message : '暂时无法加载消息';
      }
    } finally {
      t.loading = t.busyOlder = false;
      _notify();
      if (!syncing && _again) {
        _again = false;
        _schedule();
      }
    }
  }

  void _event(String type, Json data) {
    if (closed) return;
    switch (type) {
      case 'presence.changed':
        if (live.state != ConnectionState.online) return;
        final String id = data['userId'];
        _changed[id] = ++_revision;
        _presence[id] = data['online'] == true;
        _notify();
      case 'join_request.changed':
        final String id = data['groupId'];
        final group = repo.rooms[id];
        joinRevision++;
        if (data['state'] == 'pending' && group?.room.canManage == true) {
          groupsAwaitingReview.add(id);
          notice = '「${group!.room.title}」有新的入群申请';
        } else if (group != null && groupsAwaitingReview.contains(id)) {
          unawaited(refreshReviewBadge(group));
        } else if (group?.room.canManage != true &&
            (data['state'] == 'approved' || data['state'] == 'rejected')) {
          _inboxNotice(
            '群 $id 的入群申请已${data['state'] == 'approved' ? '通过' : '被拒绝'}',
          );
        }
        _notify();
      case 'session.revoked':
        onExpired();
      case 'profile.changed':
        updateProfile().catchError((Object e) {
          error = '无法更新昵称';
          _notify();
        });
      case 'invitation.changed':
        if (data['state'] != 'pending') {
          if (sentInvitations.remove(data['invitationId']) != null) {
            _inboxNotice(switch (data['state']) {
              'accepted' => '对方已同意私聊申请',
              'declined' => '对方已拒绝私聊申请',
              _ => '私聊申请已失效',
            });
          }
          _inboxRevision++;
          inbox = inbox.where((i) => i.id != data['invitationId']).toList();
          _notify();
        }
        _schedule(full: true);
      case 'conversation.changed':
        if (data['active'] == false) {
          _forget(data['conversationId'], data['membershipId']);
        } else if (data['readOnly'] == true) {
          final t = repo.rooms[data['conversationId']];
          if (t != null && t.room.membership == data['membershipId']) {
            _readOnly(t);
          }
        }
        _schedule(full: true);
      case 'message.edited':
      case 'message.file_invalidated':
      case 'message.recalled':
        final m = Message.fromJson(data['message']);
        final t = repo.rooms[m.roomId];
        if (t != null && t.room.membership == data['membershipId']) {
          repo.applyChanges(t, [m]);
          _notify();
        }
        _schedule();
      case 'message.created':
        final m = Message.fromJson(data['message']);
        final t = repo.rooms[m.roomId];
        if (t != null &&
            !t.room.readOnly &&
            t.room.membership == data['membershipId']) {
          if (m.seq > t.room.latest && t.latestVersion(m).changeSeq == 0) {
            alerts.receive(t, m, foreground: foreground, viewing: viewing == t);
          }
          if (repo.accept(t, m)) {
            repo.outbox.save().catchError(_storageError);
          }
          _notify();
        }
        _schedule();
      case 'read.updated':
        final t = repo.rooms[data['conversationId']];
        if (t != null && !t.room.readOnly && t.room.applyReceipt(data)) {
          if (t != active) {
            t.mentions.discardRead(t.room.read);
            t.replies.discardRead(t.room.read);
          }
          if (t.room.unread == 0) alerts.dismiss(t.room);
          alerts.syncBadge();
          repo.cache?.workspace.saveRoom(t.room);
          _notify();
        }
        if (t?.room.membership != data['membershipId']) _schedule();
      case 'session.ready':
      case 'sync.required':
        _schedule(full: true);
    }
  }

  void _storageError(Object e) {
    error = '无法更新本机待发记录';
    _notify();
  }

  bool _covered = false;
  Timeline? get viewing => foreground && !_covered ? active : null;

  void conversationVisible(Timeline t, bool visible) {
    if (active != t) return;
    _covered = !visible;
    if (!visible) _read?.cancel();
  }

  void markVisible(Timeline t, int seq, bool visible) {
    if (active != t) return;
    _read?.cancel();
    if (!visible ||
        t.hasNewer ||
        localOnly ||
        t.room.readOnly ||
        t.showingLocal ||
        viewing != t ||
        seq <= t.room.read ||
        closed) {
      return;
    }
    _read = Timer(const Duration(milliseconds: 350), () async {
      if (viewing != t ||
          !canSend(t) ||
          t.showingLocal ||
          t.hasNewer ||
          seq <= t.room.read) {
        return;
      }
      try {
        final receipt = await repo.api.markRead(t.room, seq);
        if (repo.live(t) && t.room.applyReceipt(receipt)) {
          if (t.room.unread == 0) alerts.dismiss(t.room);
          alerts.syncBadge();
          repo.cache?.workspace.saveRoom(t.room);
          _notify();
        }
      } catch (e) {
        _handle(e);
      }
    });
  }

  Future<void> editMessage(Timeline t, Message m, String text) async {
    if (!m.editableBy(me.id)) throw const ChatError('只能编辑自己发送的文本', 403);
    if (text.trim().isEmpty) throw const ChatError('消息不能为空', 400);
    if (utf8.encode(text).length > 16384) {
      throw const ChatError('消息超过 16 KiB，请分段发送', 400);
    }
    await _changeMessage(t, m, text: text);
  }

  Future<void> recallMessage(Timeline t, Message m) => _changeMessage(t, m);

  Future<void> _changeMessage(Timeline t, Message m, {String? text}) async {
    if (t.room.readOnly) throw const ChatError('当前私聊为只读', 403);
    if (!repo.owns(t) || m.roomId != t.room.id || m.seq < t.room.visibleFrom) {
      throw const ChatError('会话已失效', 403);
    }
    final current = t.latestVersion(m);
    if (current.recalled) throw const ChatError('消息已撤回', 409);
    if (text == null && !t.canRecall(current, me.id)) {
      throw const ChatError('没有权限撤回这条消息', 403);
    }
    if (text != null && m.changeSeq != current.changeSeq) {
      throw const ChatError('这条消息已更新，请重新编辑', 409, null, 'MESSAGE_CHANGED');
    }
    try {
      final result = await _action(
        () => text == null
            ? repo.api.recallMessage(t.room, m.id)
            : repo.api.editMessage(t.room, m, text),
      );
      if (!repo.owns(t)) return;
      if (result.id != m.id ||
          result.roomId != m.roomId ||
          result.seq != m.seq ||
          result.sender != m.sender ||
          (text == null && !result.recalled)) {
        throw const ChatError('消息信息不一致，请刷新会话', 409);
      }
      repo.applyChanges(t, [result]);
      _notify();
      _schedule();
    } on ChatError catch (e) {
      if (e.status == 409 || e.status == 404) _schedule();
      if (e.code == 'CONVERSATION_READ_ONLY') _readOnly(t);
      final hint = switch (e.code) {
        'CONVERSATION_READ_ONLY' => '当前私聊为只读',
        'MESSAGE_CHANGED' => '这条消息已在其他设备修改，请查看最新内容后再编辑',
        'MESSAGE_NOT_EDITABLE' => '这条消息已撤回或无法编辑',
        'MESSAGE_FORBIDDEN' => '没有权限操作这条消息',
        _ => e.message,
      };
      throw ChatError(hint, e.status, e.retryAfter, e.code);
    }
  }

  Future<void> send(Timeline t, String text) async {
    if (!canSend(t) || text.trim().isEmpty) return;
    t.draft = '';
    await _enqueue(t, text, replyTo: t.takeReply());
  }

  Future<void> sendSticker(Timeline t, Sticker sticker) async {
    if (!canSend(t)) return;
    await _enqueue(t, '', stickerId: sticker.id, replyTo: t.takeReply());
  }

  String? forwardError(Timeline source, ForwardSource message) {
    if (!repo.owns(source) ||
        message.roomId != source.room.id ||
        (message is PendingForward &&
            message.membership != source.room.membership) ||
        message.seq < source.room.visibleFrom) {
      return '原会话已失效';
    }
    final current = message is Message
        ? source.latestVersion(message)
        : source.changedAt(message.seq);
    if (source.isRecalled(message.messageId) || current?.recalled == true) {
      return '这条消息已撤回';
    }
    if (current != null &&
        (current.id != message.messageId ||
            current.file?.id != message.file?.id ||
            (message is Message &&
                message.file == null &&
                current.changeSeq != message.changeSeq))) {
      return '消息已更新，请重新选择';
    }
    if (message.file == null && message.forwardText.trim().isEmpty) {
      return '无法转发空消息';
    }
    return null;
  }

  Future<void> forwardMessage(
    Timeline source,
    ForwardSource message,
    Timeline recipient,
  ) async {
    final error = forwardError(source, message);
    if (error != null) throw ChatError(error, 409);
    if (!canSend(recipient)) {
      throw ChatError(localOnly ? disconnected : '此会话已无法发送消息', 409);
    }
    // Forwarding must leave the recipient's composer and saved draft intact.
    final current = switch (message) {
      GroupFile item => source.latestFile(item),
      Message m => source.latestVersion(m),
      PendingForward pending => pending,
    };
    final item = await _enqueue(
      recipient,
      message.forwardText,
      forward: message.file == null
          ? null
          : PendingForward(current, source.room.membership),
    );
    if (item.state == Delivery.failed) {
      throw ChatError(item.error ?? '转发失败，请在目标会话重试', 409);
    }
    if (!repo.live(recipient) || recipient.pending.contains(item)) {
      throw const ChatError('转发未确认，请查看目标会话', 409);
    }
  }

  Future<Outgoing> _enqueue(
    Timeline t,
    String text, {
    PendingForward? forward,
    String? stickerId,
    ReplyPreview? replyTo,
  }) async {
    final item = Outgoing(
      t.room.id,
      t.room.membership,
      ChatApi.newId(),
      text,
      DateTime.now(),
      forward: forward,
      stickerId: stickerId,
      replyTo: replyTo,
    );
    repo.outbox.items[item.clientId] = item;
    t.pending.add(item);
    await deliver(t, item);
    return item;
  }

  Future<void> sendFile(Timeline t, PendingFile file) => sendFiles(t, [file]);

  Future<void> sendFiles(
    Timeline t,
    List<PendingFile> files, {
    bool fromComposer = true,
  }) async {
    if (!canSend(t) || files.isEmpty) return;
    final replyTo = fromComposer ? t.takeReply() : null;
    final batch = [
      for (final file in files)
        Outgoing(
          t.room.id,
          t.room.membership,
          ChatApi.newId(),
          '',
          DateTime.now(),
          file: file,
          replyTo: replyTo,
          state: Delivery.uploading,
        ),
    ];
    for (final item in batch) {
      repo.outbox.items[item.clientId] = item;
      t.pending.add(item);
    }
    for (final item in batch) {
      if (!canSend(t)) break;
      if (item.state == Delivery.uploading) await deliver(t, item);
    }
  }

  void cancelUpload(Outgoing item) {
    if (item.state != Delivery.uploading ||
        repo.outbox.items[item.clientId] != item) {
      return;
    }
    if (!uploads.running(item)) {
      item.state = Delivery.failed;
      item.error = '上传已取消';
      _notify();
    } else {
      uploads.cancel(item);
    }
  }

  Future<File> original(
    Timeline t,
    Attachment file,
    ValueChanged<double> progress, {
    bool background = false,
  }) => _action(() async {
    if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
    final target = await repo.cache!.original(
      t.room,
      file,
      progress: progress,
      background: background,
    );
    if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
    return target;
  }, cached: true);

  Future<Uint8List> thumbnail(Timeline t, Attachment file, CancelToken token) =>
      _action(() async {
        if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
        if ((localOnly || t.room.readOnly) && repo.cache == null) {
          throw const ChatError(disconnected);
        }
        final bytes =
            await (repo.cache?.thumbnail(t.room, file) ??
                repo.api.files.thumbnail(file.id, token));
        if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
        return bytes;
      }, cached: true);

  Future<void> download(
    Timeline t,
    Attachment file,
    File target,
    CancelToken token,
    ValueChanged<double> progress,
  ) => _action(() async {
    if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
    if (t.room.readOnly) throw const ChatError('此文件未缓存到本机', 404);
    await repo.api.files.download(file, target, token, progress);
    if (!repo.owns(t)) throw const ChatError('会话已失效', 403);
  });

  void discard(Timeline t, Outgoing item) {
    if (!repo.owns(t) || item.state != Delivery.failed) return;
    t.pending.remove(item);
    repo.outbox.items.remove(item.clientId);
    repo.outbox.releaseFile(item);
    repo.outbox.save().catchError(_storageError);
    _notify();
  }

  Timeline _forwardSource(PendingForward forward) {
    final source = repo.rooms[forward.roomId];
    if (source == null) throw const ChatError('原会话已失效', 409);
    // An outbox item can be restored before the source history is opened.
    if (source.changedAt(forward.seq) == null &&
        source.room.membership == forward.membership) {
      final saved = repo.cache?.messages.read(
        source.room,
        forward.seq,
        forward.seq,
      )[forward.seq];
      if (saved != null && saved.recalled) source.applyVersion(saved);
    }
    final error = forwardError(source, forward);
    if (error != null) throw ChatError(error, 409);
    return source;
  }

  Future<void> _uploadCached(Timeline target, Outgoing item) async {
    final forward = item.forward!;
    final file = forward.file;
    final source = _forwardSource(forward);
    // Only finalized originals in this account and membership pass lookup.
    // The upload reads the immutable cache directly, without transcoding it.
    final cached = await repo.cache?.lookup(source.room, file);
    if (!repo.live(target) || !target.pending.contains(item)) return;
    _forwardSource(forward);
    if (cached == null) {
      throw const ChatError('附件已失效，本机没有完整缓存，无法转发', 410);
    }
    if (!uploads.start(item)) return;
    // The server rejected the original request. Binding a new upload is a
    // different operation and therefore needs its own idempotency key.
    repo.outbox.items.remove(item.clientId);
    item.clientId = ChatApi.newId();
    item.file = PendingFile(
      cached.path,
      file.name,
      file.size,
      ChatApi.newId(),
      mime: file.mediaType,
      mediaType: file.category,
      isAnimated: file.isAnimated,
    );
    item.state = Delivery.uploading;
    repo.outbox.items[item.clientId] = item;
    _notify();
    await repo.outbox.save();
  }

  Future<void> deliver(Timeline t, Outgoing item) async {
    if (localOnly) return;
    bool valid() =>
        repo.live(t) &&
        t.pending.contains(item) &&
        item.membership == t.room.membership;
    if (!valid() || (item.file != null && !uploads.start(item))) return;
    item.file?.progress = 0;
    item.state = item.file == null ? Delivery.sending : Delivery.uploading;
    item.error = null;
    _notify();
    try {
      await repo.outbox.save();
      // A retry of an unconfirmed forward must query the same UUID first,
      // even if a later event marked the attachment invalid.
      if (valid() && item.serverForward && item.forward!.file.isInvalid) {
        await _uploadCached(t, item);
      }
      for (var attempt = 0; valid(); attempt++) {
        try {
          if (item.forward case final forward?) _forwardSource(forward);
          if (item.state == Delivery.uploading) {
            await uploads.prepare(t, item);
            if (!valid()) return;
            if (item.forward case final forward?) _forwardSource(forward);
            item.state = Delivery.sending;
            _notify();
          }
          final result = await repo.api.send(item);
          if (!valid()) return;
          if (repo.accept(t, result)) {
            await repo.outbox.save();
          } else if (valid()) {
            // An earlier push or page may still be in flight. Keep the
            // optimistic row until history has filled the sequence gap.
            await load(t);
            if (valid()) {
              item.state = Delivery.failed;
              item.error = '消息已提交，等待同步';
            }
          }
          _schedule();
          return;
        } on ChatError catch (e) {
          if (valid() &&
              item.serverForward &&
              e.status == 410 &&
              e.code == 'FILE_INVALID') {
            await _uploadCached(t, item);
            continue;
          }
          if (!e.transient || attempt >= 2 || !foreground) rethrow;
          final delay = e.retryAfter ?? Duration(seconds: 1 << attempt);
          if (item.state == Delivery.uploading) {
            await uploads.wait(item, delay);
          } else {
            await Future<void>.delayed(delay);
          }
        }
      }
    } catch (e) {
      if (!valid()) return;
      _handle(e);
      if (e is ChatError && e.code == 'CONVERSATION_READ_ONLY') {
        _readOnly(t);
        return;
      }
      item.state = Delivery.failed;
      item.error = e is ChatError ? e.message : '无法保存待发消息';
      if (item.stickerId != null &&
          e is ChatError &&
          (e.status == 404 || e.status == 410)) {
        item.error = '表情或会话已失效，请重新打开收藏或会话';
      }
      if (item.serverForward && e is ChatError) {
        item.error = switch (e.code) {
          'FILE_TOO_LARGE' => '附件超过服务器大小限制，无法转发',
          'FILE_QUOTA' => '附件存储空间不足，无法转发',
          'NOT_FOUND' => '原附件已撤回或不可见，无法转发',
          _ when e.status == 403 => '没有权限转发此附件',
          _ => e.message,
        };
      }
      if (item.replyTo != null && e is ChatError) {
        if (e.code == 'REPLY_TARGET_RECALLED') {
          item.error = '原消息已撤回，无法回复';
        } else if (e.code == 'NOT_FOUND') {
          item.error = '原消息或附件不存在，或你已无权访问';
        }
      }
    } finally {
      uploads.finish(item);
      _notify();
    }
  }
}
