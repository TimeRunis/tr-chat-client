import 'dart:collection';

import 'models.dart';

/// Nickname mentions are plain text. Match a longer display name first so
/// @林一一 is not treated as @林一 when both people are in the group.
class MentionMatcher {
  MentionMatcher(this.me, Iterable<String> names)
    : pattern = _pattern({me, ...names});

  final String me;
  final RegExp pattern;

  static RegExp _pattern(Set<String> names) {
    final sorted = names.where((s) => s.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return RegExp(
      '[@＠](${sorted.map(RegExp.escape).join('|')})(?![a-zA-Z0-9_])',
    );
  }

  bool mentionsMe(String text) =>
      me.isNotEmpty && pattern.allMatches(text).any((m) => m[1] == me);
}

/// A temporary index over unread messages. Nothing is written back to
/// the server, and jumping to a message never changes its read state.
class MentionQueue {
  final _items = SplayTreeMap<int, Message>();
  int scannedThrough = 0;
  Message? after(int seq) {
    final key = _items.firstKeyAfter(seq);
    return key == null ? null : _items[key];
  }

  bool contains(Message item) => _items[item.seq]?.id == item.id;
  void discardRead(int read) => _items.removeWhere((seq, _) => seq <= read);
  List<Message> get items => _items.values.toList(growable: false);

  void track(
    Conversation room,
    Person me,
    MentionMatcher matcher,
    Message item, {
    int? read,
  }) {
    if (item.roomId != room.id || item.seq < room.visibleFrom) return;
    final old = _items[item.seq];
    if (old == null && item.seq <= (read ?? room.read)) return;
    if (old != null && old.changeSeq > item.changeSeq) return;
    if (item.sender == me.id ||
        item.recalled ||
        item.file != null ||
        !matcher.mentionsMe(item.text)) {
      _items.remove(item.seq);
    } else {
      _items[item.seq] = item;
    }
  }
}

/// Unread replies to the current user's messages. This uses the same local
/// reminder behavior as mentions while keeping the reply target out of the
/// conversation preview text.
class ReplyQueue {
  final _items = SplayTreeMap<int, Message>();
  int scannedThrough = 0;

  Message? after(int seq) {
    final key = _items.firstKeyAfter(seq);
    return key == null ? null : _items[key];
  }

  void discardRead(int read) => _items.removeWhere((seq, _) => seq <= read);

  void track(Conversation room, Person me, Message item, {int? read}) {
    if (item.roomId != room.id || item.seq < room.visibleFrom) return;
    final old = _items[item.seq];
    final quote = item.replyTo;
    if (old == null && item.seq <= (read ?? room.read)) return;
    if (old != null && old.changeSeq > item.changeSeq) return;
    if (item.sender == me.id ||
        item.recalled ||
        quote == null ||
        quote.sender != me.id) {
      _items.remove(item.seq);
    } else {
      _items[item.seq] = item;
    }
  }
}
