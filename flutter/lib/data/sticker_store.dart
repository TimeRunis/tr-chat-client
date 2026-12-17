import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';
import 'chat_api.dart';

/// Favorites belong to the signed-in account. A sticker survives loss of its source message.
class StickerStore {
  StickerStore(this.account, this.api, {this.support});
  final String account;
  final ChatApi api;
  final Directory? support;
  final _pending = <String, Future<File>>{};

  Future<List<Sticker>> list() => api.stickers();

  Future<File> _target(Sticker item) async {
    final root = support ?? await getApplicationSupportDirectory();
    final key = sha256.convert(utf8.encode(account));
    final id = sha256.convert(utf8.encode(item.id));
    return File(p.join(root.path, 'stickers', '$key', '$id.${item.extension}'));
  }

  Future<File> content(Sticker item) => _pending.putIfAbsent(
    item.id,
    () => _load(item).whenComplete(() {
      _pending.remove(item.id);
    }),
  );

  Future<File> _load(Sticker item) async {
    final target = await _target(item);
    if (await target.exists() && await target.length() == item.size) {
      return target;
    }
    await target.parent.create(recursive: true);
    final temp = File('${target.path}.part');
    await api.files.downloadSticker(item, temp);
    return temp.rename(target.path);
  }

  Future<void> remove(Iterable<Sticker> items) async {
    final batch = items.toList();
    await api.removeStickers(batch.map((s) => s.id).toList());
    for (final item in batch) {
      try {
        await _pending[item.id];
      } catch (_) {
        // A failed download can leave a partial copy.
      }
      try {
        final target = await _target(item);
        for (final file in [target, File('${target.path}.part')]) {
          if (await file.exists()) await file.delete();
        }
      } on FileSystemException {
        // The server already removed these favorites.
      }
    }
  }
}
