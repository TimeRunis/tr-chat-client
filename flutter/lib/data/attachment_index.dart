import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'cache_database.dart';

/// Only completed, verified files are indexed. Paths are relative to this
/// account so the index survives iOS moving the application container.
class AttachmentIndex extends CacheDatabase {
  AttachmentIndex(this.root) : super(root, 'attachments.sqlite');
  final Directory root;

  @override
  void initialize(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS entries (
        reference TEXT PRIMARY KEY,
        category TEXT NOT NULL,
        scope TEXT NOT NULL, folder TEXT NOT NULL, name TEXT NOT NULL,
        bytes INTEGER NOT NULL, modified INTEGER NOT NULL,
        digest TEXT NOT NULL
      ) WITHOUT ROWID;
      CREATE INDEX IF NOT EXISTS entries_path ON entries(scope,folder,name);
    ''');
  }

  static final _folder = RegExp(r'^[0-9a-f]{32}$');
  static final _original = RegExp(r'^original(?:\.[a-z0-9]{1,10})?$');

  Future<File?> find(String reference, {String? expected}) async {
    final row = access<Row?>(
      null,
      (db) => db.select('SELECT * FROM entries WHERE reference=?', [
        reference,
      ]).firstOrNull,
    );
    if (row == null || (expected != null && row['digest'] != expected)) {
      return null;
    }
    final String scope = row['scope'],
        folder = row['folder'],
        name = row['name'];
    if (!_folder.hasMatch(scope) ||
        !_folder.hasMatch(folder) ||
        (row['category'] == 'thumbnail'
            ? name != 'thumb'
            : !_original.hasMatch(name))) {
      return null;
    }
    final file = File(p.join(root.path, scope, folder, name));
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size != row['bytes'] ||
        stat.modified.microsecondsSinceEpoch != row['modified']) {
      return null;
    }
    return file;
  }

  bool alias(String existing, String reference, String digest) {
    return access(false, (db) {
      db.execute(
        '''INSERT OR REPLACE INTO entries
        SELECT ?,category,scope,folder,name,bytes,modified,?
        FROM entries WHERE reference=?''',
        [reference, digest, existing],
      );
      return db.updatedRows == 1;
    });
  }

  // A legacy directory may outlive its message. Keep a path-based alias so
  // even those file IDs remain usable when the redundant bytes are removed.
  static String diskRef(File file) =>
      'disk:${p.basename(file.parent.parent.path)}:${p.basename(file.parent.path)}:${p.basename(file.path)}';

  bool redirect(
    File duplicate,
    File keep,
    FileStat stat,
    String category,
    String digest,
    String? shared,
  ) {
    final scope = p.basename(keep.parent.parent.path);
    final folder = p.basename(keep.parent.path);
    final name = p.basename(keep.path);
    return access(false, (db) {
      db.execute('BEGIN IMMEDIATE');
      try {
        db.execute(
          '''UPDATE entries SET scope=?,folder=?,name=?,bytes=?,modified=?
          WHERE scope=? AND folder=? AND name=?''',
          [
            scope,
            folder,
            name,
            stat.size,
            stat.modified.microsecondsSinceEpoch,
            p.basename(duplicate.parent.parent.path),
            p.basename(duplicate.parent.path),
            p.basename(duplicate.path),
          ],
        );
        for (final ref in [diskRef(duplicate), ?shared]) {
          db.execute('INSERT OR REPLACE INTO entries VALUES(?,?,?,?,?,?,?,?)', [
            ref,
            category,
            scope,
            folder,
            name,
            stat.size,
            stat.modified.microsecondsSinceEpoch,
            digest,
          ]);
        }
        db.execute('COMMIT');
        return true;
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }, create: true);
  }

  void record(
    File file,
    FileStat stat,
    String category,
    String digest,
    Iterable<String> references,
  ) {
    final directory = file.parent;
    access<void>(null, (db) {
      db.execute('BEGIN');
      try {
        for (final ref in references) {
          db.execute('INSERT OR REPLACE INTO entries VALUES(?,?,?,?,?,?,?,?)', [
            ref,
            category,
            p.basename(directory.parent.path),
            p.basename(directory.path),
            p.basename(file.path),
            stat.size,
            stat.modified.microsecondsSinceEpoch,
            digest,
          ]);
        }
        db.execute('COMMIT');
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }, create: true);
  }

  void remove(Iterable<String> categories) {
    access<void>(null, (db) {
      for (final name in categories) {
        db.execute('DELETE FROM entries WHERE category=?', [name]);
      }
    });
  }
}

/// Stream the file once. A large video must not occupy the UI isolate.
Future<String> attachmentDigest(String path) async {
  Future<String> read() async =>
      (await sha256.bind(File(path).openRead()).first).toString();
  if (await File(path).length() < 256 * 1024) return read();
  return Isolate.run(read);
}
