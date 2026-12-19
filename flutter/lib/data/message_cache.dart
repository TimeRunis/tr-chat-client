import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../domain/models.dart';
import 'cache_database.dart';

/// One database per server and user, shared by private chats and groups.
/// Server sequence numbers are unique within one membership.
class MessageCache extends CacheDatabase {
  MessageCache(Directory root) : super(root, 'messages.sqlite');
  @override
  void initialize(Database db) {
    db.execute('''
        CREATE TABLE IF NOT EXISTS messages (
          room TEXT NOT NULL,
          membership TEXT NOT NULL,
          seq INTEGER NOT NULL,
          payload TEXT NOT NULL,
          PRIMARY KEY (room, membership, seq)
        ) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS change_progress (
          room TEXT NOT NULL, membership TEXT NOT NULL, completed INTEGER NOT NULL,
          PRIMARY KEY(room, membership)
        ) WITHOUT ROWID;
      ''');
  }

  // Older installations stored the membership and messages but no room header.
  List<Json> legacyHeaders() => access(<Json>[], (db) {
    final result = <Json>[];
    for (final row in db.select('''
      SELECT room, membership, MAX(seq) AS latest, MIN(seq) AS first
      FROM messages GROUP BY room,membership
    ''')) {
      final id = row['room'];
      result.add({
        'conversationId': id,
        'membershipId': row['membership'],
        'title': '会话 $id',
        'latestSeq': '${row['latest']}',
        'visibleFromSeq': '${row['first']}',
        'readSeq': '0',
        'unreadCount': '0',
        'lastActivityAt': DateTime.fromMillisecondsSinceEpoch(
          0,
          isUtc: true,
        ).toIso8601String(),
      });
    }
    return result;
  });

  // LIMIT counts local rows, not sequence numbers. A gap cannot hide older pages.
  List<Message> page(
    Conversation room, {
    int? before,
    int? after,
    int limit = 31,
    bool onlyFiles = false,
  }) => access(<Message>[], (db) {
    final result = <Message>[];
    for (final row in db.select(
      '''
          SELECT seq,payload FROM messages WHERE room=? AND membership=? AND seq>=?
          ${before == null ? '' : 'AND seq<?'}
          ${after == null ? '' : 'AND seq>?'}
          ${onlyFiles ? "AND json_valid(payload) AND json_extract(payload,'\$.file') IS NOT NULL" : ""}
          ORDER BY seq ${after == null ? 'DESC' : 'ASC'} LIMIT ?
        ''',
      [room.id, room.membership, room.localFrom, ?before, ?after, limit],
    )) {
      try {
        final m = Message.fromJson(jsonDecode(row['payload']));
        if (m.roomId == room.id && m.seq == row['seq']) result.add(m);
      } on Object {
        // Skip broken entries. Online history can refill them.
      }
    }
    return result;
  });

  Map<int, Message> read(Conversation room, int first, int last) {
    if (first > last) return {};
    return access(<int, Message>{}, (db) {
      final result = <int, Message>{};
      for (final row in db.select(
        'SELECT seq, payload FROM messages WHERE room=? AND membership=? AND seq BETWEEN ? AND ?',
        [room.id, room.membership, first, last],
      )) {
        try {
          final m = Message.fromJson(jsonDecode(row['payload']));
          if (m.roomId == room.id &&
              m.seq == row['seq'] &&
              m.seq >= room.localFrom) {
            result[m.seq] = m;
          }
        } on Object {
          // A malformed row is just a gap. The next response will replace it.
        }
      }
      return result;
    });
  }

  List<Message> unreadMentions(Conversation room) => access(<Message>[], (db) {
    final result = <Message>[];
    for (final row in db.select(
      '''
      SELECT seq, payload FROM messages WHERE room=? AND membership=? AND seq>=? AND seq>?
      AND (instr(payload,'@')>0 OR instr(payload,'＠')>0)
    ''',
      [room.id, room.membership, room.visibleFrom, room.read],
    )) {
      try {
        final m = Message.fromJson(jsonDecode(row['payload']));
        if (m.roomId == room.id && m.seq == row['seq']) result.add(m);
      } on Object {
        // Normal history sync can refill damaged rows.
      }
    }
    return result;
  });

  int completed(Conversation room) => access<int>(0, (db) {
    final row = db.select(
      'SELECT completed FROM change_progress WHERE room=? AND membership=?',
      [room.id, room.membership],
    ).firstOrNull;
    return row?['completed'] ?? 0;
  });

  bool complete(Conversation room, int target) => access(false, (db) {
    db.execute(
      'INSERT INTO change_progress VALUES(?,?,?) '
      'ON CONFLICT(room,membership) DO UPDATE SET completed=max(completed,excluded.completed)',
      [room.id, room.membership, target],
    );
    return true;
  }, create: true);

  bool put(Conversation room, Iterable<Message> items) {
    if (items.isEmpty) return true;
    return access(false, (db) {
      final insert = db.prepare(r'''
        INSERT INTO messages VALUES(?,?,?,?) ON CONFLICT(room,membership,seq)
        DO UPDATE SET payload=excluded.payload WHERE
        CASE WHEN json_valid(messages.payload) THEN
          COALESCE(CAST(json_extract(messages.payload,'$.changeSeq') AS INTEGER),0) <
          CAST(json_extract(excluded.payload,'$.changeSeq') AS INTEGER)
          OR (json_extract(messages.payload,'$.changeSeq') = json_extract(excluded.payload,'$.changeSeq')
            AND json_extract(messages.payload,'$.file.fileId') = json_extract(excluded.payload,'$.file.fileId')
            AND json_extract(excluded.payload,'$.file.sha256') IS NOT NULL
            AND (json_extract(messages.payload,'$.file.sha256') IS NULL OR
              (json_extract(excluded.payload,'$.file.sha256Source') = 'server'
                AND json_extract(messages.payload,'$.file.sha256Source') IS NOT 'server')))
          OR (json_extract(messages.payload,'$.changeSeq') IS NULL AND messages.payload<>excluded.payload)
        ELSE 1 END
        ''');
      try {
        db.execute('BEGIN');
        for (final m in items) {
          if (m.roomId == room.id && m.seq >= room.visibleFrom) {
            insert.execute([room.id, room.membership, m.seq, jsonEncode(m)]);
          }
        }
        db.execute('COMMIT');
        return true;
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      } finally {
        insert.close();
      }
    }, create: true);
  }
}
