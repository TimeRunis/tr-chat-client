import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/chat_api.dart';
import '../data/local_files.dart';
import '../domain/models.dart';
import '../domain/timeline.dart';
import 'chat_controller.dart';

const _title = '转发到其他应用';

Future<bool> shareExternally(
  ChatController chat,
  Timeline source,
  ForwardSource message, {
  required Rect origin,
  required bool Function() active,
}) async {
  void check() {
    final error = chat.forwardError(source, message);
    if (error != null) throw ChatError(error, 409);
  }

  check();
  final file = message.file;
  File? copy;
  var handedOff = false;
  try {
    if (file != null) {
      // lookup accepts only finalized originals with the expected byte count.
      // In particular, this action must never start a download or use a URL.
      final cached = await chat.repo.cache?.lookup(source.room, file);
      if (cached == null) {
        throw const ChatError('请先下载完整文件，或等待缓存完成后再转发', 409);
      }
      if (!active()) return false;
      check();
      // Keep the cache private and give the receiving app the actual filename.
      copy = await _shareTarget(file.name);
      await cached.copy(copy.path);
      if (await copy.length() != file.size) {
        throw const ChatError('文件不完整，请重新下载', 409);
      }
    }
    if (!active()) return false;
    check();
    if (Platform.isWindows) {
      // share_plus on Windows retains omitted fields between requests. Explicit
      // empty values prevent a previous file from accompanying a later text.
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      await channel.invokeMethod<String>('share', {
        'title': _title,
        'text': message.forwardText,
        'paths': [if (copy != null) copy.path],
        'mimeTypes': [if (file != null) file.mediaType],
      });
      handedOff = true;
      return true;
    }
    final result = await SharePlus.instance.share(
      ShareParams(
        title: _title,
        sharePositionOrigin: origin,
        text: file == null ? message.forwardText : null,
        files: copy == null
            ? null
            : [XFile(copy.path, mimeType: file!.mediaType)],
      ),
    );
    return result.status != ShareResultStatus.dismissed;
  } on FileSystemException {
    throw const ChatError('无法准备分享文件，请检查缓存和本机剩余空间', 409);
  } finally {
    if (copy != null && !handedOff) await LocalFiles.removeTemporary(copy);
  }
}

Future<File> _shareTarget(String name) async {
  if (!Platform.isWindows) return LocalFiles.temporary(name);
  // The Windows share UI reads asynchronously after the channel returns.
  // Only retire old export copies, never the app's attachment cache.
  final root = Directory(
    p.join((await getTemporaryDirectory()).path, 'tr-chat-share'),
  );
  await root.create(recursive: true);
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  await for (final dir in root.list(followLinks: false)) {
    if (dir is! Directory || !p.basename(dir.path).startsWith('export-')) {
      continue;
    }
    try {
      if (!(await dir.stat()).modified.isBefore(cutoff)) continue;
      await for (final item in dir.list(followLinks: false)) {
        if (item is File) await item.delete();
      }
      await dir.delete();
    } on FileSystemException {
      // Another window or a receiving application may still be using the file.
    }
  }
  final dir = await root.createTemp('export-');
  return File(p.join(dir.path, LocalFiles.safeName(name)));
}
