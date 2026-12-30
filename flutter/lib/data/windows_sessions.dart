import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/registration.dart';
import 'device_store.dart';

/// The OS releases file locks even if the process exits without signing out.
/// No username, server address or credential is written into a lock file.
class WindowsSessions {
  WindowsSessions({this.directory = getApplicationSupportDirectory});
  final Future<Directory> Function() directory;
  Directory? _root;
  RandomAccessFile? _primary, _account;
  bool get primary => _primary != null;

  Future<RandomAccessFile?> _claim(String name) async {
    final root = _root ??= await directory();
    final file = File(p.join(root.path, '$name.lock'));
    final handle = file.openSync(mode: FileMode.append);
    try {
      handle.lockSync(FileLock.exclusive, 0, 1);
      return handle;
    } on FileSystemException catch (e) {
      handle.closeSync();
      if (e.osError?.errorCode == 33) return null; // ERROR_LOCK_VIOLATION
      rethrow;
    }
  }

  Future<bool> claimPrimary() async {
    _primary ??= await _claim('session');
    return primary;
  }

  Future<bool> claimAccount(Uri server, String account) async {
    final normalized = accountKey(account);
    final key = sha256.convert(
      utf8.encode(jsonEncode([server.toString(), normalized])),
    );
    _account = await _claim('account-$key');
    return _account != null;
  }

  void release() {
    _account?.closeSync();
    _account = null;
    _primary?.closeSync();
    _primary = null;
  }
}

/// Windows secure storage rewrites one encrypted map for all keys. Serialize
/// the plugin's read-modify-write operations across independent processes.
class WindowsStore implements DeviceStore {
  WindowsStore(this.inner, this.sessions);
  final DeviceStore inner;
  final WindowsSessions sessions;

  Future<T> _locked<T>(Future<T> Function() action) async {
    for (var i = 0; i < 250; i++) {
      final handle = await sessions._claim('storage');
      if (handle != null) {
        try {
          return await action();
        } finally {
          handle.closeSync();
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    throw const FileSystemException('Secure storage is busy');
  }

  @override
  Future<String?> read(String key) => _locked(() => inner.read(key));

  // A login history update must hold the same lock across read and write.
  Future<void> edit(Future<void> Function(DeviceStore store) action) =>
      _locked(() => action(inner));

  @override
  Future<void> write(String key, String? value) =>
      _locked(() => inner.write(key, value));
}
