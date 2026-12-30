import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../domain/models.dart';
import '../domain/mentions.dart';
import '../domain/timeline.dart';
import 'chat_api.dart';
import 'attachment_cache.dart';
import 'account_caches.dart';
import 'device_store.dart';
import 'cache_database.dart';

part 'cache_optimization.dart';

class ChatRepository {
  ChatRepository(this.api, this.me, this.outbox, {this.cache, this.accounts});
  final AccountCaches? accounts;
  final AttachmentCache? cache;
  final ChatApi api;
  late final optimization = CacheOptimization._(this);
  void Function(Conversation, Message)? onChange;
  Person me;
  final Outbox outbox;
  final rooms = <String, Timeline>{};
  // Bridge the first frame after acknowledgement without retaining every
  // decoded upload in a long-lived conversation. The disk cache takes over.
  final _sentPreviews = Expando<WeakReference<Uint8List>>();
  Uint8List? sentPreview(Attachment file) => _sentPreviews[file]?.target;
  bool loaded = false;
  bool closed = false;
  int _revision = 0;
  bool owns(Timeline t) => !closed && identical(rooms[t.room.id], t);
  bool live(Timeline t) => owns(t) && !t.room.readOnly;

  final _matchers =
      Expando<({String name, List<Person> roster, MentionMatcher matcher})>();

  void _track(Timeline t, Message m, {int? read}) {
    if (t.room.group &&
        (t.mentions.contains(m) ||
            (m.seq > (read ?? t.room.read) &&
                (m.text.contains('@') || m.text.contains('＠'))))) {
      var cached = _matchers[t];
      if (cached == null ||
          cached.name != me.name ||
          cached.roster != t.members) {
        final names = t.members.map((p) => p.name);
        cached = _matchers[t] = (
          name: me.name,
          roster: t.members,
          matcher: MentionMatcher(me.name, names),
        );
      }
      t.mentions.track(t.room, me, cached.matcher, m, read: read);
    }
    t.replies.track(t.room, me, m, read: read);
  }

  void restore() {
    final storage = cache;
    if (storage == null) return;
    final workspace = storage.workspace;
    me = workspace.profile(me.id) ?? me;
    final headers = workspace.headers();
    final legacy = headers.isEmpty && !workspace.hasSnapshot;
    for (final header in legacy ? storage.messages.legacyHeaders() : headers) {
      final room = Conversation.fromJson(header);
      final latest = storage.messages.page(room, limit: 1).firstOrNull;
      if (latest != null && !room.readOnly) {
        header['lastMessage'] = latest.toJson();
        if (latest.seq >= room.latest) {
          header['latestSeq'] = '${latest.seq}';
          header['lastActivityAt'] = latest.time.toUtc().toIso8601String();
        }
      }
      final timeline = Timeline(Conversation.fromJson(header));
      if (room.group) timeline.members = workspace.members(room);
      rooms[room.id] = timeline;
      for (final m in storage.messages.unreadMentions(timeline.room)) {
        _track(timeline, m);
      }
      for (final m in storage.messages.unreadReplies(timeline.room, me.id)) {
        _track(timeline, m);
      }
      if (legacy) {
        workspace.saveRoom(timeline.room);
        int? before;
        while (true) {
          final files = storage.messages.page(
            room,
            before: before,
            limit: 100,
            onlyFiles: true,
          );
          _index(timeline, files);
          if (files.length < 100) break;
          before = files.last.seq;
        }
      }
    }
    _restorePending();
    // Leave loaded=false until a complete server snapshot has been reconciled.
  }

  void localHistory(Timeline t, {bool older = false}) {
    if (!owns(t) || (!older && t.showingLocal)) return;
    final page =
        cache?.messages.page(t.room, before: older ? t.localOldest : null) ??
        <Message>[];
    final m = t.room.last;
    if (!older && m != null) {
      if (m.seq >= t.room.visibleFrom &&
          (page.isEmpty || page.first.seq < m.seq)) {
        page.insert(0, m);
      }
    }
    t.showLocal(page);
  }

  void _index(Timeline t, Iterable<Message> page) {
    final visible = page.where((m) => m.file != null && !t.isRecalled(m.id));
    final files = visible.map((m) {
      final sender = m.sender == me.id
          ? me.name
          : !t.room.group
          ? t.room.title
          : t.members.where((p) => p.id == m.sender).firstOrNull?.name ??
                '成员 ${m.sender}';
      return GroupFile.fromMessage(m, sender);
    });
    cache?.workspace.indexFiles(t.room, files);
  }

  Future<GroupFilePage> localFiles(
    Timeline t,
    FileCategory category,
    String? cursor,
  ) async {
    final items = <GroupFile>[];
    final storage = cache;
    if (storage == null) return (items: items, next: null);
    var before = cursor == null ? null : int.tryParse(cursor);
    while (owns(t)) {
      final rows = storage.workspace.files(t.room, category, before);
      for (final item in rows) {
        if (!owns(t)) throw const ChatError('会话已失效', 403);
        if (await storage.lookup(t.room, item.file) == null) continue;
        if (t.isRecalled(item.messageId)) continue;
        if (items.length == 30) {
          return (items: items, next: '${items.last.seq}');
        }
        items.add(item);
      }
      if (rows.length < 64) break;
      before = rows.last.seq;
    }
    if (!owns(t)) throw const ChatError('会话已失效', 403);
    return (items: items, next: null);
  }

  void _evict(Timeline? t) {
    if (t != null) {
      unawaited(
        cache?.remove(t.room).catchError((Object _) {
          // A subsequent full sync will recheck membership visibility.
        }),
      );
    }
  }

  Timeline put(Conversation room) {
    final old = rooms[room.id];
    final previous = old?.room.last;
    final Timeline current;
    if (old != null && old.room.membership == room.membership) {
      // Only a new membership can make a deleted direct chat writable.
      if (old.room.readOnly && !room.readOnly) return old;
      if (room.readOnly && !old.room.readOnly) {
        unawaited(cache?.stopTransfers(old.room));
        if (old.initialized || old.loading) localHistory(old);
      }
      if (room.latest >= old.room.latest || room.readOnly) {
        old.replaceSummary(room);
      }
      current = old;
    } else {
      _evict(old);
      current = rooms[room.id] = Timeline(room);
    }
    final last = current.room.last;
    if (last != null &&
        last.roomId == room.id &&
        last.seq == current.room.latest &&
        last.seq >= room.visibleFrom &&
        (old != current ||
            previous?.id != last.id ||
            previous?.changeSeq != last.changeSeq ||
            previous?.replyTo?.changeSeq != last.replyTo?.changeSeq ||
            (previous != null && last.addsFileHashTo(previous)))) {
      final visible = current.applyVersion(last);
      cache?.messages.put(current.room, [visible]);
      _track(current, visible);
      if (visible.recalled) {
        cache?.workspace.hideRecalled(current.room, [visible]);
      }
      if (visible.file != null) _index(current, [visible]);
    }
    cache?.workspace.saveRoom(current.room);
    return current;
  }

  void insert(Conversation room) {
    _revision++;
    put(room);
  }

  Future<void> makeReadOnly(Timeline t) async {
    if (!live(t) || t.room.group) return;
    insert(t.room.asReadOnly());
    await _prune();
  }

  Future<void> forget(String id, String membership) async {
    if (rooms[id]?.room.membership != membership) return;
    _revision++;
    _evict(rooms.remove(id));
    await _prune();
  }

  Future<void> _prune() async {
    final count = outbox.items.length;
    outbox.items.removeWhere((_, item) {
      final room = rooms[item.roomId]?.room;
      final expired =
          room == null || room.readOnly || room.membership != item.membership;
      if (expired) outbox.releaseFile(item);
      return expired;
    });
    if (count != outbox.items.length) await outbox.save();
  }

  /// Progress is ordered by immutable ID. Recheck missing entries in the
  /// summary endpoint, which is ordered by mutable activity time.
  Future<void> refresh({bool full = false}) async {
    final revision = _revision;
    final summaries = <String, Conversation>{};
    if (!loaded || full) {
      for (final row in await api.list()) {
        final summary = Conversation.fromJson(row);
        summaries[summary.id] = summary;
      }
    }
    final progress = await api.list(progress: true);
    final missing = {...rooms.keys, ...summaries.keys};
    final needs = <String>{};
    for (final row in progress) {
      final String id = row['conversationId'];
      missing.remove(id);
      final s = summaries[id] ?? rooms[id]?.room;
      if (s == null ||
          s.membership != row['membershipId'] ||
          s.readOnly != (row['readOnly'] == true) ||
          s.latest != int.parse(row['latestSeq']) ||
          s.latestChange != int.parse(row['latestChangeSeq'] ?? '0') ||
          s.read != int.parse(row['readSeq']) ||
          s.unread != int.parse(row['unreadCount']) ||
          (s.group &&
              (s.role != row['role'] ||
                  s.title != row['title'] ||
                  s.avatarUrl != row['avatarUrl'] ||
                  s.openJoin != (row['joinPolicy'] == 'open') ||
                  s.historyPolicy !=
                      readHistoryPolicy(row['historyPolicy'])))) {
        needs.add(id);
      }
    }
    final ids = {...needs, ...missing}.toList();
    for (var i = 0; i < ids.length; i += 100) {
      final batch = ids.sublist(i, min(i + 100, ids.length));
      for (final row in await api.list(ids: batch)) {
        final room = Conversation.fromJson(row);
        summaries[room.id] = room;
        missing.remove(room.id);
      }
    }
    if (closed || revision != _revision) return;
    for (final room in summaries.values) {
      put(room);
    }
    for (final id in missing) {
      _evict(rooms.remove(id));
    }
    for (final row in progress) {
      final t = rooms[row['conversationId']];
      final target = int.parse(row['latestChangeSeq'] ?? '0');
      if (t == null ||
          t.room.readOnly ||
          t.room.membership != row['membershipId'] ||
          target == 0) {
        continue;
      }
      await _catchUpChanges(t, target);
      if (closed || revision != _revision) return;
    }
    if (!loaded || full) {
      try {
        await cache?.reconcile(rooms.values.map((t) => t.room));
      } on FileSystemException {
        // A locked index must not block chat sync.
      }
    }
    if (closed) return;
    _restorePending();
    loaded = true;
    await _prune();
  }

  // Receiving a push tells us nothing about earlier changes we may have missed.
  // Only checkpoint the captured progress target once every page is durable.
  Future<void> _catchUpChanges(Timeline t, int target) async {
    final room = t.room;
    final store = cache?.messages;
    final generation = store?.generation;
    var cursor = store?.completed(room) ?? t.completedChanges;
    if (cursor >= target) return;
    var persisted = true;
    while (live(t)) {
      final page = await api.changes(room.id, cursor);
      if (!live(t) || generation != store?.generation) return;
      for (final m in page.items) {
        if (m.roomId != room.id ||
            m.seq < room.visibleFrom ||
            m.changeSeq <= cursor) {
          throw const ChatError('会话消息变更无效，请刷新会话', 409);
        }
      }
      if (!applyChanges(t, page.items)) persisted = false;
      final next = page.next;
      if (next == null) break;
      if (next <= cursor ||
          page.items.isEmpty ||
          next != page.items.last.changeSeq) {
        throw const ChatError('消息变更分页异常，请重试', 409);
      }
      cursor = next;
    }
    if (live(t) && persisted && (store?.complete(room, target) ?? true)) {
      t.completedChanges = target;
    }
  }

  // On restart, older edits and recalls may only exist on disk. Resolve a
  // delayed push before it can populate the live buffer or the file index.
  Message _applyIncoming(Timeline t, Message m) {
    final quote = m.replyTo;
    if (quote != null && t.knownAt(quote.seq) == null) {
      final stored = cache?.messages.read(
        t.room,
        quote.seq,
        quote.seq,
      )[quote.seq];
      m = m.withReply(quote.refreshed(stored));
    }
    if (!m.recalled &&
        t.changedAt(m.seq) == null &&
        (m.changeSeq > 0 || m.seq <= t.room.latest)) {
      final saved = cache?.messages.read(t.room, m.seq, m.seq)[m.seq];
      if (saved != null && saved.id == m.id && saved.changeSeq > m.changeSeq) {
        return t.applyVersion(saved);
      }
    }
    return t.applyVersion(m);
  }

  bool applyChanges(Timeline t, Iterable<Message> changes) {
    if (!live(t)) return false;
    final items = changes
        .where(
          (m) =>
              m.roomId == t.room.id &&
              m.seq >= t.room.visibleFrom &&
              m.changeSeq > 0,
        )
        .map((m) => _applyIncoming(t, m))
        .toList();
    final saved = cache?.messages.put(t.room, items) ?? true;
    final hidden = cache?.workspace.hideRecalled(t.room, items) ?? true;
    _index(t, items);
    for (final m in items) {
      _track(t, m);
      onChange?.call(t.room, m);
    }
    return saved && hidden;
  }

  void _restorePending() {
    for (final item in outbox.items.values) {
      final t = rooms[item.roomId];
      if (t != null &&
          !t.room.readOnly &&
          item.membership == t.room.membership &&
          !t.pending.contains(item)) {
        final quote = item.replyTo;
        if (quote != null && t.knownAt(quote.seq) == null) {
          final stored = cache?.messages.read(
            t.room,
            quote.seq,
            quote.seq,
          )[quote.seq];
          if (stored != null && stored.id == quote.id) t.applyVersion(stored);
        }
        t.pending.add(item);
      }
    }
  }

  bool accept(Timeline t, Message msg, {bool persist = true}) {
    if (!live(t) || msg.roomId != t.room.id || msg.seq < t.room.visibleFrom) {
      return false;
    }
    msg = persist ? _applyIncoming(t, msg) : t.applyVersion(msg);
    if (persist) {
      cache?.messages.put(t.room, [msg]);
      if (msg.recalled) cache?.workspace.hideRecalled(t.room, [msg]);
      if (msg.file != null) _index(t, [msg]);
    }
    _track(t, msg);
    final item = outbox.items[msg.clientId];
    final mine =
        msg.sender == me.id &&
        item != null &&
        item.roomId == msg.roomId &&
        t.room.membership == item.membership;
    final upload = mine && msg.file != null && item.file?.fileId == msg.file!.id
        ? item.file
        : null;
    final preview = upload?.thumbnail;
    if (preview != null) _sentPreviews[msg.file!] = WeakReference(preview);
    // Receiving history or a push only indexes attachments. The visible
    // thumbnail and the opened viewer decide which bytes to request.
    final caching = upload == null
        ? null
        : cache?.warm(
            t.room,
            msg.file!,
            source: File(upload.path),
            preview: preview,
          );
    final appended = t.append(msg);
    if (!appended && msg.seq > t.synced) return false;
    if (mine) {
      outbox.items.remove(msg.clientId);
      if (caching != null) {
        unawaited(caching.whenComplete(() => outbox.releaseFile(item)));
      } else {
        outbox.releaseFile(item);
      }
      t.pending.removeWhere((item) => item.clientId == msg.clientId);
      return true;
    }
    return false;
  }

  Future<void> _merge(Timeline t, List<Message> page, {bool? older}) async {
    page = page.map(t.applyVersion).toList();
    t.merge(page, moreBefore: older);
    cache?.workspace.hideRecalled(t.room, page);
    _index(t, page);
    bool changed = false;
    for (final m in page) {
      if (accept(t, m, persist: false)) changed = true;
    }
    if (changed) await outbox.save();
  }

  // Summaries only carry the last message. Scan the unread interval for
  // earlier mentions without advancing the live cursor or downloading media.
  Future<void> scanMentions(Timeline t) async {
    final room = t.room;
    if (!owns(t) || room.unread == 0) return;
    final read = room.read;
    final scanned = max(t.mentions.scannedThrough, t.replies.scannedThrough);
    var start = max(room.visibleFrom, max(read, scanned) + 1);
    final generation = cache?.messages.generation;
    while (start <= room.latest &&
        owns(t) &&
        generation == cache?.messages.generation) {
      final end = min(start + 99, room.latest);
      await _range(t, start, end, backwards: false, scanAfter: read);
      if (generation != cache?.messages.generation) return;
      t.mentions.scannedThrough = end;
      t.replies.scannedThrough = end;
      start = end + 1;
    }
  }

  // A page can contain several holes, e.g. two pushes received out of order.
  // Walk from the visible edge and keep each request inside a single hole.
  Future<void> _range(
    Timeline t,
    int first,
    int last, {
    required bool backwards,
    int? scanAfter,
    void Function()? onCached,
    List<Message>? window,
  }) async {
    final room = t.room;
    final store = cache?.messages;
    final generation = store?.generation;
    final known = store?.read(room, first, last) ?? <int, Message>{};
    final summary = room.last;
    if (summary != null &&
        summary.roomId == room.id &&
        summary.seq == room.latest) {
      final saved = known[summary.seq];
      if (saved == null ||
          (saved.changeSeq <= summary.changeSeq &&
              !saved.addsFileHashTo(summary))) {
        known[summary.seq] = summary;
      }
    }
    Message? at(int seq) => window != null
        ? t.knownAt(seq) ?? known[seq]
        : t.changedAt(seq) ?? t.buffered[seq] ?? known[seq];
    Future<void> consume(List<Message> items, bool older) async {
      if (window != null) {
        window.addAll(items);
      } else if (scanAfter != null) {
        for (final m in items) {
          _track(t, t.latestVersion(m), read: scanAfter);
        }
      } else {
        await _merge(t, items, older: backwards ? older : null);
      }
    }

    final step = backwards ? -1 : 1;
    var cursor = backwards ? last : first;
    bool inside(int seq) => seq >= first && seq <= last;
    while (inside(cursor) && live(t)) {
      if (window == null &&
          scanAfter == null &&
          !backwards &&
          cursor <= t.synced) {
        cursor = t.synced + 1;
        continue;
      }
      final items = <Message>[];
      while (inside(cursor) && at(cursor) != null) {
        items.add(at(cursor)!);
        cursor += step;
      }
      if (items.isNotEmpty) {
        await consume(items, cursor >= room.visibleFrom);
        if (owns(t) && inside(cursor)) onCached?.call();
        continue;
      }
      var count = 1;
      while (inside(cursor + count * step) &&
          at(cursor + count * step) == null) {
        count++;
      }
      final page = await api.history(
        room.id,
        before: backwards ? cursor + 1 : null,
        after: backwards ? null : cursor - 1,
        limit: count,
      );
      if (!live(t)) return;
      final start = backwards ? cursor - count + 1 : cursor;
      if (page.items.length != count ||
          page.items.indexed.any(
            (e) => e.$2.roomId != room.id || e.$2.seq != start + e.$1,
          )) {
        throw const ChatError('消息记录不完整，请重试');
      }
      if (generation == store?.generation) {
        store?.put(room, page.items);
        if (window != null) {
          // Focused pages bypass _merge but still belong in the file index.
          final current = page.items.map(t.latestVersion).toList();
          cache?.workspace.hideRecalled(room, current);
          _index(t, current);
        }
      }
      cursor += count * step;
      await consume(page.items, cursor >= room.visibleFrom);
    }
  }

  // Never merge a distant page into the live sync cursor before the gap
  // closes. A cache hit can be displayed even when its neighbours are missing.
  Future<List<Message>> around(
    Timeline t,
    int seq, {
    required bool local,
  }) async {
    final room = t.room;
    if (!owns(t) || seq < room.localFrom || seq > max(t.latest, t.synced)) {
      return [];
    }
    final first = max(room.localFrom, seq - 15);
    final last = min(max(t.latest, t.synced), seq + 15);
    final saved = cache?.messages.read(room, first, last);
    Message? at(int i) => t.knownAt(i) ?? saved?[i];
    final target = at(seq);
    if (target != null) {
      final result = [target];
      for (var i = seq - 1; i >= first && at(i) != null; --i) {
        result.add(at(i)!);
      }
      for (var i = seq + 1; i <= last && at(i) != null; ++i) {
        result.add(at(i)!);
      }
      return result;
    }
    if (local || !live(t)) return [];
    final page = <Message>[];
    await _range(t, first, last, backwards: true, window: page);
    return page;
  }

  Future<void> extendHistory(
    Timeline t, {
    required bool newer,
    required bool local,
  }) async {
    final start = t.displayedOldest!;
    final end = t.windowEnd!;
    if (local || !live(t)) {
      final page =
          cache?.messages.page(
            t.room,
            before: newer ? t.latestStart : start,
            after: newer ? end : null,
            limit: 30,
          ) ??
          <Message>[];
      if (newer && page.length < 30 && t.latestStart != null) {
        page.add(t.knownAt(t.latestStart!)!);
      }
      t.showHistory(page, atStart: !newer && page.length < 30);
      return;
    }
    final first = newer ? end + 1 : max(t.room.visibleFrom, start - 30);
    final last = newer
        ? min((t.oldest ?? t.latest + 1) - 1, end + 30)
        : start - 1;
    final page = <Message>[];
    await _range(t, first, last, backwards: !newer, window: page);
    if (!live(t) || t.displayedOldest != start || t.windowEnd != end) return;
    t.showHistory(page);
  }

  Future<void> history(
    Timeline t, {
    bool older = false,
    void Function()? onCached,
  }) async {
    if (!live(t)) {
      localHistory(t, older: older);
      return;
    }
    final floor = t.room.visibleFrom;
    if (!t.initialized && !older) {
      // Render an existing consecutive block before attempting to fill gaps.
      // The most recent summary can be isolated from a previous cached page.
      final end = t.latest;
      final start = max(floor, end - 29);
      final cached = cache?.messages.read(t.room, start, end);
      if (cached != null && cached.isNotEmpty) {
        final base = cached.keys.reduce(min);
        final block = <Message>[];
        for (var i = base; i <= end && cached.containsKey(i); i++) {
          block.add(cached[i]!);
        }
        await _merge(t, block, older: base > floor);
        if (!live(t)) return;
        if (t.synced < end || base > start) onCached?.call();
        if (base > start) {
          try {
            await _range(
              t,
              start,
              base - 1,
              backwards: true,
              onCached: onCached,
            );
          } catch (_) {
            t.retryOlder = true;
            rethrow;
          }
        }
      }
    }
    if (!t.initialized || older) {
      final end = older && t.oldest != null ? t.oldest! - 1 : t.latest;
      if (end < floor) {
        t.merge([], moreBefore: false);
      } else {
        try {
          await _range(
            t,
            max(floor, end - 29),
            end,
            backwards: true,
            onCached: onCached,
          );
        } catch (_) {
          t.retryOlder = t.initialized && t.hasOlder;
          rethrow;
        }
      }
      if (older) return;
    }
    while (live(t) && t.synced < t.latest) {
      await _range(
        t,
        t.synced + 1,
        min(t.latest, t.synced + 100),
        backwards: false,
        onCached: onCached,
      );
    }
  }

  Future<void> roster(Timeline t) async {
    final result = await api.members(t.room.id);
    if (owns(t)) {
      t.members = result;
      for (final item in t.mentions.items) {
        _track(t, item);
      }
      cache?.workspace.saveMembers(t.room, result);
    }
  }
}
