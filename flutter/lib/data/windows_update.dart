import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class WindowsUpdate {
  static RandomAccessFile? _instance;
  // Lock a byte beyond the executable so the OS loader can still read it.
  static const _offset = 0x7fffffff;

  static void registerInstance() {
    RandomAccessFile? handle;
    try {
      handle = File(Platform.resolvedExecutable).openSync();
      handle.lockSync(FileLock.shared, _offset, _offset + 1);
      _instance = handle;
    } on FileSystemException {
      handle?.closeSync();
      // Some network drives do not support locks. Disable in-place updates.
    }
  }

  static void _requireSingleInstance() {
    final handle = _instance;
    if (handle == null) throw const FileSystemException();
    handle.unlockSync(_offset, _offset + 1);
    try {
      handle.lockSync(FileLock.exclusive, _offset, _offset + 1);
      handle.unlockSync(_offset, _offset + 1);
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 33) throw const OtherWindowsOpen();
      rethrow;
    } finally {
      handle.lockSync(FileLock.shared, _offset, _offset + 1);
    }
  }

  static Future<void> apply(File file, String hash, CancelToken token) async {
    _requireSingleInstance();
    final root = File(Platform.resolvedExecutable).parent;
    final stage = await root.createTemp('.tr-update-');
    var started = false;
    try {
      await _extract(file, hash, stage);
      if (token.isCancelled) return;
      // Run a copy outside the installation so the updater can update itself.
      final helper = await File(p.join(root.path, 'data', 'tr_chat_update.exe'))
          .copy(p.join(file.parent.path, 'tr_chat_update.exe'));
      if (token.isCancelled) return;
      _requireSingleInstance();
      await Process.start(
        helper.path,
        [pid.toString(), stage.path],
        workingDirectory: file.parent.path,
        mode: ProcessStartMode.detached,
      );
      started = true;
      await discardDownload(file);
      await const MethodChannel('tr_chat/window').invokeMethod<void>('quit');
    } finally {
      if (!started) await stage.delete(recursive: true);
    }
  }

  static Future<void> discardDownload(File file) async {
    try {
      await file.delete();
      // The active helper may keep the temp directory open until restart.
      await file.parent.delete();
    } on FileSystemException {
      // A temp file may be in use or already removed.
    }
  }

  static Future<void> _extract(File file, String hash, Directory stage) =>
      Isolate.run(() => extract(file, hash, stage));

  // Only ever write into a new, private working directory. Never extract an
  // archive over the live application, even when the download was verified.
  static void extract(File file, String hash, Directory stage) {
    if (file.lengthSync() > 256 * 1024 * 1024) throw const FormatException();
    final bytes = file.readAsBytesSync();
    if (sha256.convert(bytes).toString() != hash) throw const FormatException();
    final decoder = ZipDecoder();
    final zip = decoder.decodeBytes(bytes, verify: true);
    final names = <String>{};
    final parts = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$');
    final device = RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)');
    var size = 0;
    if (zip.length > 4096 ||
        decoder.directory.fileHeaders.length != zip.length) {
      throw const FormatException();
    }
    for (final entry in zip) {
      final name = entry.name;
      if (entry.isSymbolicLink || !name.startsWith('TR Chat/')) {
        throw const FormatException();
      }
      final relative = name.substring('TR Chat/'.length);
      if (entry.isDirectory && relative.isEmpty) continue;
      final key = relative.toLowerCase().replaceFirst(RegExp(r'/$'), '');
      size += entry.size;
      if (entry.size < 0 ||
          size > 512 * 1024 * 1024 ||
          !names.add(key) ||
          key
              .split('/')
              .any(
                (s) =>
                    !parts.hasMatch(s) || s.endsWith('.') || device.hasMatch(s),
              ) ||
          !(key == 'tr_chat.exe' ||
              key == 'native_assets.json' ||
              key == 'data' ||
              key.startsWith('data/') ||
              !key.contains('/') && key.endsWith('.dll'))) {
        throw const FormatException();
      }
    }

    for (final name in [
      'tr_chat.exe',
      'flutter_windows.dll',
      'sqlite3.dll',
      'data/app.so',
      'data/icudtl.dat',
      'data/tr_chat_update.exe',
      'data/flutter_assets/AssetManifest.bin',
    ]) {
      final entry = zip.findFile('TR Chat/$name');
      if (entry == null || !entry.isFile || entry.size == 0) {
        throw const FormatException();
      }
    }
    for (final entry in zip.where((e) => e.isFile)) {
      final out = File(p.join(stage.path, entry.name));
      out.parent.createSync(recursive: true);
      out.createSync(exclusive: true);
      out.writeAsBytesSync(entry.content);
    }
  }
}

class OtherWindowsOpen implements Exception {
  const OtherWindowsOpen();
}
