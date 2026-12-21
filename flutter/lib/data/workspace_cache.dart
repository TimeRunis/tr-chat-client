import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../domain/models.dart';
import 'cache_database.dart';

/// A login's navigation data survives clearing messages. No token or message body.
class WorkspaceCache extends CacheDatabase {
  WorkspaceCache(Directory root) : super(root, 'workspace.sqlite');

  @override
  void initialize(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS profile (id TEXT PRIMARY KEY, name TEXT NOT NULL, avatar TEXT);
      CREATE TABLE IF NOT EXISTS rooms (
        id TEXT NOT NULL, membership TEXT NOT NULL, header TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1, members TEXT, PRIMARY KEY(id,membership)
      );
      CREATE TABLE IF NOT EXISTS files (
        room TEXT NOT NULL, membership TEXT NOT NULL, seq INTEGER NOT NULL,
        category TEXT NOT NULL, entry TEXT NOT NULL,
        PRIMARY KEY(room, membership, seq)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS cache_upgrades (
        name TEXT PRIMARY KEY, state TEXT NOT NULL
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS downloaded_files (
        id TEXT PRIMARY KEY, room TEXT NOT NULL, membership TEXT NOT NULL,
        category TEXT NOT NULL, header TEXT NOT NULL, file TEXT NOT NULL,
        completed_at INTEGER NOT NULL
      ) WITHOUT ROWID;
    ''');
  }

  Json? get attachmentUpgrade => access<Json?>(null, (db) {
    final row = db
        .select(
          "SELECT state FROM cache_upgrades WHERE name='attachment_hash_v1'",
        )
        .firstOrNull;
    return row == null ? null : jsonDecode(row['state']) as Json;
  });

  bool saveAttachmentUpgrade(Json state) => access(false, (db) {
    db.execute(
      "INSERT OR REPLACE INTO cache_upgrades VALUES('attachment_hash_v1',?)",
      [jsonEncode(state)],
    );
    return true;
  }, create: true);

  List<Json> downloadedFiles() => access(
    <Json>[],
    (db) => [
      for (final row in db.select(
        'SELECT id,header,file,completed_at FROM downloaded_files ORDER BY completed_at DESC',
      ))
        {
          'id': row['id'],
          'header': jsonDecode(row['header']),
          'file': jsonDecode(row['file']),
          'completedAt': row['completed_at'],
        },
    ],
  );

  void saveDownloadedFile(Conversation room, Attachment file) => access<void>(
    null,
    (db) => db.execute(
      'INSERT OR REPLACE INTO downloaded_files VALUES(?,?,?,?,?,?,?)',
      [
        '${room.id}:${room.membership}:${file.id}',
        room.id,
        room.membership,
        file.category.name,
        jsonEncode(room.header),
        jsonEncode(file.toJson()),
        DateTime.now().millisecondsSinceEpoch,
      ],
    ),
    create: true,
  );

  void removeDownloadedFile(String id) => access<void>(
    null,
    (db) => db.execute('DELETE FROM downloaded_files WHERE id=?', [id]),
  );

  bool get hasSnapshot => access(
    false,
    (db) => db.select('SELECT 1 FROM rooms LIMIT 1').isNotEmpty,
  );

  Person? profile(String id) => access<Person?>(null, (db) {
    final row = db.select('SELECT name,avatar FROM profile WHERE id=?', [
      id,
    ]).firstOrNull;
    return row == null
        ? null
        : Person(id, row['name'], 'member', row['avatar']);
  });

  void saveProfile(Person user) => access<void>(null, (db) {
    db.execute('INSERT OR REPLACE INTO profile VALUES (?,?,?)', [
      user.id,
      user.name,
      user.avatarUrl,
    ]);
  }, create: true);

  void saveRoom(Conversation room) => access<void>(null, (db) {
    db.execute(
      '''
      INSERT INTO rooms(id,membership,header) VALUES(?,?,?)
      ON CONFLICT(id,membership) DO UPDATE SET header=excluded.header, active=1
      WHERE header<>excluded.header OR active=0
    ''',
      [room.id, room.membership, jsonEncode(room.header)],
    );
  }, create: true);

  void saveMembers(Conversation room, List<Person> members) =>
      access<void>(null, (db) {
        db.execute('UPDATE rooms SET members=? WHERE id=? AND membership=?', [
          jsonEncode(members),
          room.id,
          room.membership,
        ]);
      });

  List<Json> headers() => access(<Json>[], (db) {
    final result = <Json>[];
    for (final row in db.select('SELECT header FROM rooms WHERE active=1')) {
      try {
        final data = jsonDecode(row['header']) as Json;
        Conversation.fromJson(data);
        result.add(data);
      } on Object {
        // One damaged row must not prevent restoring other rooms.
      }
    }
    return result;
  });

  List<Person> members(Conversation room) => access(<Person>[], (db) {
    final raw = db.select(
      'SELECT members FROM rooms WHERE id=? AND membership=?',
      [room.id, room.membership],
    ).firstOrNull?['members'];
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .cast<Json>()
          .map(Person.fromJson)
          .toList();
    } on Object {
      return [];
    }
  });

  bool hideRecalled(Conversation room, Iterable<Message> messages) {
    final ids = messages.where((m) => m.recalled).map((m) => m.seq).toList();
    if (ids.isEmpty) return true;
    return access(false, (db) {
      final placeholders = List.filled(ids.length, '?').join(',');
      db.execute(
        'DELETE FROM files WHERE room=? AND membership=? AND seq IN ($placeholders)',
        [room.id, room.membership, ...ids],
      );
      return true;
    }, create: true);
  }

  void indexFiles(Conversation room, Iterable<GroupFile> items) {
    if (items.isEmpty) return;
    access<void>(null, (db) {
      db.execute('BEGIN');
      try {
        for (final f in items) {
          if (f.roomId != room.id || f.seq < room.visibleFrom) continue;
          db.execute(
            '''INSERT INTO files VALUES(?,?,?,?,?)
            ON CONFLICT(room,membership,seq) DO UPDATE SET entry=excluded.entry
            WHERE entry<>excluded.entry''',
            [
              room.id,
              room.membership,
              f.seq,
              f.file.category.name,
              jsonEncode(f),
            ],
          );
        }
        db.execute('COMMIT');
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }, create: true);
  }

  List<GroupFile> files(
    Conversation room,
    FileCategory category,
    int? before,
  ) => access(<GroupFile>[], (db) {
    final result = <GroupFile>[];
    for (final row in db.select(
      '''
          SELECT entry FROM files WHERE room=? AND membership=? AND seq>=?
          ${before == null ? '' : 'AND seq<?'}
          ${category == FileCategory.all ? '' : 'AND category=?'}
          ORDER BY seq DESC LIMIT 64
        ''',
      [
        room.id,
        room.membership,
        room.localFrom,
        ?before,
        if (category != FileCategory.all) category.name,
      ],
    )) {
      try {
        final f = GroupFile.fromJson(jsonDecode(row['entry']));
        if (f.roomId == room.id &&
            f.seq >= room.localFrom &&
            (before == null || f.seq < before)) {
          result.add(f);
        }
      } on Object {
        // Damaged metadata can be restored during the next sync.
      }
    }
    return result;
  });

  void clearFiles(FileCategory category) => access<void>(null, (db) {
    db.execute('DELETE FROM files WHERE category=?', [category.name]);
    db.execute('DELETE FROM downloaded_files WHERE category=?', [
      category.name,
    ]);
  });

  // Revocation changes visibility only. Physical deletion requires manual cleanup.
  void hide(String id, String membership) => access<void>(null, (db) {
    db.execute('UPDATE rooms SET active=0 WHERE id=? AND membership=?', [
      id,
      membership,
    ]);
  });

  void reconcile(Iterable<Conversation> rooms) => access<void>(null, (db) {
    final active = {for (final room in rooms) room.id: room.membership};
    for (final row in db.select(
      'SELECT id,membership FROM rooms WHERE active=1',
    )) {
      if (active[row['id']] != row['membership']) {
        hide(row['id'], row['membership']);
      }
    }
  });
}
