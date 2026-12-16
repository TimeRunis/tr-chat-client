import 'dart:collection';

import 'models.dart';
import 'mentions.dart';

/// A page is authoritative. An out-of-order push must not move the catch-up cursor.
class Timeline {
  Timeline(this.room);
  Conversation room;
  final mentions = MentionQueue();
  final _messages = SplayTreeMap<int, Message>();
  // Push and send acknowledgements may arrive ahead of a history request.
  // They are valid cache entries but cannot advance the continuous cursor yet.
  final buffered = SplayTreeMap<int, Message>();
  // Changes can precede a history page, including one already in flight.
  // Keep them separate so neither the read cursor nor the list gains holes.
  final _changes = <int, Message>{};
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
    final known =
        _changes[m.seq] ??
        _messages[m.seq] ??
        buffered[m.seq] ??
        _local?[m.seq] ??
        (room.last?.seq == m.seq ? room.last : null);
    if (known == null) return m;
    return known.id != m.id || known.recalled || known.changeSeq >= m.changeSeq
        ? known
        : m;
  }

  Message applyVersion(Message m) {
    if (m.roomId != room.id || m.seq < room.visibleFrom) return m;
    final current = latestVersion(m);
    if (current.changeSeq == 0 && !current.recalled) return current;
    if (current.recalled) _recalled.add(current.id);
    _changes[m.seq] = current;
    if (_messages.containsKey(m.seq)) _messages[m.seq] = current;
    if (buffered.containsKey(m.seq)) buffered[m.seq] = current;
    if (_local?.containsKey(m.seq) == true) _local![m.seq] = current;
    if (room.last?.id == current.id) room.last = current;
    return current;
  }

  Message? changedAt(int seq) => _changes[seq];

  int get latest {
    final seq = buffered.lastKey() ?? 0;
    return seq > room.latest ? seq : room.latest;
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
  }

  List<Message> get messages =>
      (_local ?? _messages).values.toList(growable: false);
  int get synced => _messages.lastKey() ?? (room.visibleFrom - 1);
  int? get oldest => _messages.firstKey();
  bool get hasOlder => showingLocal ? _localHasOlder : _hasOlder;
  bool initialized = false,
      _hasOlder = false,
      loading = false,
      retryOlder = false,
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
  }

  void replaceSummary(Conversation next) {
    assert(room.membership == next.membership);
    if (next.readOnly) {
      pending.clear();
      draft = '';
      mentions.discardRead(next.latest);
      room = next;
      return;
    }
    if (next.last case final m?) next.last = applyVersion(m);
    if (next.read < room.read) {
      next.read = room.read;
      next.unread = next.latest <= room.read ? 0 : room.unread;
    }
    room = next;
  }
}
