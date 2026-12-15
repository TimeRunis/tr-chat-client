import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

abstract class CacheDatabase {
  CacheDatabase(Directory root, String name)
    : _file = File(p.join(root.path, name));
  void initialize(Database db);
  final File _file;
  Database? _db;
  bool _closed = false;
  int generation = 0;
  void Function()? onFailure;

  Database _open() {
    if (_db != null) return _db!;
    _file.parent.createSync(recursive: true);
    final db = sqlite3.open(_file.path);
    try {
      db.execute('PRAGMA journal_mode=WAL');
      db.execute('PRAGMA synchronous=NORMAL');
      db.execute('PRAGMA secure_delete=ON');
      initialize(db);
      return _db = db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  // Disk errors must not prevent delivery or acknowledgement of messages.
  T access<T>(T fallback, T Function(Database db) run, {bool create = false}) {
    if (_closed) return fallback;
    try {
      if (!create && _db == null && !_file.existsSync()) return fallback;
      return run(_open());
    } on Exception {
      onFailure?.call();
      return fallback;
    }
  }

  Iterable<File> get _files sync* {
    yield _file;
    for (final suffix in ['-wal', '-shm', '-journal']) {
      yield File('${_file.path}$suffix');
    }
  }

  int get bytes {
    var size = 0;
    for (final file in _files) {
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.file) size += stat.size;
    }
    return size;
  }

  void clear() {
    generation++;
    _db?.close();
    _db = null;
    for (final file in _files) {
      if (file.existsSync()) file.deleteSync();
    }
  }

  void close() {
    _closed = true;
    _db?.close();
    _db = null;
  }
}
