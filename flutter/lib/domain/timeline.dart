import 'dart:collection';

import 'models.dart';
import 'mentions.dart';

/// A page is authoritative. An out-of-order push must not move the catch-up cursor.
class Timeline {
  Timeline(this.room) {
    _captureUnreadJump(room);
  }
  Conversation room;
  final mentions = MentionQueue();
  final replies = ReplyQueue();
  int? unreadJumpSeq;
  int unreadJumpCount = 0;
  int _unreadJumpDismissedLatest = 0;

  void _captureUnreadJump(Conversation source) {
    if (unreadJumpSeq != null ||
        source.unread <= 0 ||
        source.latest <= _unreadJumpDismissedLatest) {
      return;
    }
    unreadJumpSeq = source.read + 1 < source.visibleFrom
        ? source.visibleFrom
        : source.read + 1;
    unreadJumpCount = source.unread;
  }

  void dismissUnreadJump() {
    _unreadJumpDismissedLatest = room.latest;
    unreadJumpSeq = null;
    unreadJumpCount = 0;
  }

  final _messages = SplayTreeMap<int, Message>();
  // Push and send acknowledgements may arrive ahead of a history request.
  // They are valid cache entries but cannot advance the continuous cursor yet.
  final buffered = SplayTreeMap<int, Message>();
  // Changes can precede a history page, including one already in flight.
  // Keep them separate so neither the read cursor nor the list gains holes.
  final _changes = <int, Message>{};
  final _replyRows = <String, Set<int>>{};
  ReplyPreview? replying;
  ReplyPreview? takeReply() {
    final target = replying;
    replying = null;
    return target;
  }

  final _recalled = <String>{};
  int completedChanges = 0;
  bool isRecalled(String messageId) => _recalled.contains(messageId);
  int get recallCount => _recalled.length;
  int get fileRevision => _changes.length + recallCount;

  GroupFile latestFile(GroupFile item) {
    final updated = _changes[item.seq];
    if (updated != null &&
        updated.id == item.messageId &&
        updated.file?.isInvalid == true &&
        !item.file.isInvalid) {
      return GroupFile.fromMessage(updated, item.senderName);
    }
    return item;
  }

  bool canRecall(Message m, String user) {
    if (room.readOnly ||
        m.recalled ||
        isRecalled(m.id) ||
        m.roomId != room.id ||
        m.seq < room.visibleFrom) {
      return false;
    }
    if (m.sender == user) return true;
    if (!room.group || !room.canManage) return false;
    final role = members.where((p) => p.id == m.sender).firstOrNull?.role;
    return room.owner || role == 'member';
  }

  Message latestVersion(Message m) {
    final known = knownAt(m.seq);
    if (known == null) return m;
    if (m.addsFileHashTo(known)) return m;
    // A target can change without changing the reply's own revision.
    if (known.id == m.id &&
        !known.recalled &&
        known.changeSeq == m.changeSeq &&
        m.replyTo != null &&
        m.replyTo!.changeSeq > (known.replyTo?.changeSeq ?? -1)) {
      return known.withReply(m.replyTo);
    }
    return known.id != m.id || known.recalled || known.changeSeq >= m.changeSeq
        ? known
        : m;
  }

  ReplyPreview? resolveReply(ReplyPreview? quote) {
    if (quote == null || quote.seq < room.localFrom) return null;
    return quote.refreshed(knownAt(quote.seq));
  }

  Message applyVersion(Message m) {
    if (m.roomId != room.id || m.seq < room.visibleFrom) return m;
    var current = latestVersion(m);
    if (current.replyTo != null) {
      current = current.withReply(resolveReply(current.replyTo));
      if (current.replyTo case final quote?) {
        (_replyRows[quote.id] ??= {}).add(current.seq);
      }
    }
    if (current.changeSeq == 0 && !current.recalled) {
      final known = knownAt(m.seq);
      if (known == null || identical(current, known)) return current;
    } else {
      if (current.recalled) _recalled.add(current.id);
      _changes[m.seq] = current;
      if (replying?.id == current.id) replying = replying!.refreshed(current);
      for (final seq in _replyRows[current.id] ?? const <int>{}) {
        final reply = knownAt(seq);
        if (reply == null || reply.replyTo?.id != current.id) continue;
        _replaceRow(reply.withReply(reply.replyTo!.refreshed(current)));
      }
    }
    _replaceRow(current);
    return current;
  }

  void _replaceRow(Message m) {
    if (_changes.containsKey(m.seq)) _changes[m.seq] = m;
    if (_messages.containsKey(m.seq)) _messages[m.seq] = m;
    if (buffered.containsKey(m.seq)) buffered[m.seq] = m;
    if (_window?.containsKey(m.seq) == true) _window![m.seq] = m;
    if (_local?.containsKey(m.seq) == true) _local![m.seq] = m;
    if (room.last?.id == m.id) room.last = m;
  }

  Message? changedAt(int seq) => _changes[seq];

  int get latest {
    final seq = buffered.lastKey() ?? 0;
    return seq > room.latest ? seq : room.latest;
  }

  // A distant jump opens a separate contiguous block. New pushes and sync
  // still extend the live tail, never the gap between the two blocks.
  SplayTreeMap<int, Message>? _window;
  int? _focusSeq;
  bool _windowAtStart = false;
  bool get hasNewer => _window != null;
  int? get windowEnd => _window?.lastKey();
  int? get displayedOldest => _displayed.firstKey();
  int? get displayedNewest => _displayed.lastKey();
  SplayTreeMap<int, Message> get _displayed => _window ?? _local ?? _messages;
  Message? displayedAt(int seq) => _displayed[seq];
  Message? knownAt(int seq) =>
      _changes[seq] ??
      _messages[seq] ??
      buffered[seq] ??
      _window?[seq] ??
      _local?[seq] ??
      (room.last?.seq == seq ? room.last : null);
  bool inLatest(int seq) => (_local ?? _messages).containsKey(seq);
  int? get latestStart => (_local ?? _messages).firstKey();
  void showLatest() {
    _window = null;
    _focusSeq = null;
    _windowAtStart = false;
  }

  void showHistory(List<Message> page, {int? focus, bool atStart = false}) {
    if (focus != null) {
      showLatest();
      _focusSeq = focus;
    }
    if (_focusSeq == null) return;
    if (atStart) _windowAtStart = true;
    final block = _window ??= SplayTreeMap<int, Message>();
    for (final m in page) {
      block[m.seq] = applyVersion(m);
    }
    _joinHistory();
  }

  void _joinHistory() {
    final block = _window;
    if (block == null ||
        latestStart == null ||
        block.lastKey()! + 1 < latestStart!) {
      return;
    }
    // A push ahead of the synced tail cannot close an unverified gap.
    if (!showingLocal && block.lastKey()! > synced) return;
    (_local ?? _messages).addAll(block);
    if (showingLocal) {
      _localHasOlder = !_windowAtStart && localOldest! > room.localFrom;
    } else {
      _hasOlder = oldest! > room.visibleFrom;
    }
    showLatest();
  }

  // Offline rows can span gaps. They must never advance the live sync or read cursor.
  SplayTreeMap<int, Message>? _local;
  bool _localHasOlder = false;
  bool get showingLocal => _local != null;
  int? get localOldest => _local?.firstKey();
  void showLocal(List<Message> page) {
    final local = _local ??= SplayTreeMap<int, Message>()
      ..addAll(_messages)
      ..addAll(buffered);
    for (final m in page.take(30)) {
      local[m.seq] = applyVersion(m);
    }
    _localHasOlder = page.length > 30;
    error = null;
  }

  void resumeLive() {
    if (_local == null) return;
    // Retain any extra cached pages contiguous with the verified history.
    while (oldest != null && _local!.containsKey(oldest! - 1)) {
      final seq = oldest! - 1;
      _messages[seq] = _local![seq]!;
    }
    _local = null;
    _hasOlder = oldest != null && oldest! > room.visibleFrom;
    // Offline paging may have crossed holes. Only keep the contiguous part
    // containing the jump target when rejoining online history.
    if (_window case final block?) {
      var first = _focusSeq!, last = first;
      while (block.containsKey(first - 1)) {
        first--;
      }
      while (block.containsKey(last + 1)) {
        last++;
      }
      block.removeWhere((seq, _) => seq < first || seq > last);
      _windowAtStart = false;
      _joinHistory();
    }
  }

  List<Message> get messages => _displayed.values.toList(growable: false);
  int get synced => _messages.lastKey() ?? (room.visibleFrom - 1);
  int? get oldest => _messages.firstKey();
  bool get hasOlder => hasNewer
      ? !_windowAtStart && displayedOldest! > room.localFrom
      : showingLocal
      ? _localHasOlder
      : _hasOlder;
  bool initialized = false,
      _hasOlder = false,
      loading = false,
      retryOlder = false,
      retryNewer = false,
      busyOlder = false;
  String? error;
  String draft = '';
  List<Person> members = [];
  final List<Outgoing> pending = [];

  bool append(Message message) {
    if (message.roomId != room.id || message.seq < room.visibleFrom) {
      return false;
    }
    message = applyVersion(message);
    if (!initialized || message.seq != synced + 1) {
      if (message.seq > synced) {
        buffered[message.seq] = message;
        if (buffered.length > 100) buffered.remove(buffered.firstKey());
      }
      return false;
    }
    _messages[message.seq] = message;
    buffered.remove(message.seq);
    return true;
  }

  void merge(List<Message> page, {bool? moreBefore}) {
    for (final m in page) {
      if (m.roomId == room.id && m.seq >= room.visibleFrom) {
        _messages[m.seq] = applyVersion(m);
        buffered.remove(m.seq);
      }
    }
    if (moreBefore != null) _hasOlder = moreBefore;
    initialized = true;
    _joinHistory();
  }

  void replaceSummary(Conversation next) {
    assert(room.membership == next.membership);
    if (next.readOnly) {
      pending.clear();
      draft = '';
      replying = null;
      mentions.discardRead(next.latest);
      replies.discardRead(next.latest);
      unreadJumpSeq = null;
      unreadJumpCount = 0;
      room = next;
      return;
    }
    if (next.last case final m?) next.last = applyVersion(m);
    if (replying != null && replying!.seq < next.visibleFrom) replying = null;
    if (next.read < room.read) {
      next.read = room.read;
      next.unread = next.latest <= room.read ? 0 : room.unread;
    }
    room = next;
    _captureUnreadJump(room);
  }
}
