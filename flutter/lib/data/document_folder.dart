import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'local_files.dart';

class FolderDocument {
  const FolderDocument(this.id, this.name, this.size);
  final String id, name;
  final int? size;
}

/// Only enumerate the folder selected in the system picker. Read file bytes
/// on demand, without retaining a folder grant in the account cache.
class DocumentFolder {
  DocumentFolder(this.location, this.files);
  final String location;
  final List<FolderDocument> files;
  static const channel = MethodChannel('tr_chat/documents');

  static Future<DocumentFolder?> choose() async {
    final selected = await FlutterFileDialog.pickDirectory();
    if (selected == null) return null;
    final location = selected.toString();
    final rows = await channel.invokeListMethod<List<Object?>>(
      'list',
      location,
    );
    final files = [
      for (final row in rows!)
        FolderDocument(row[0] as String, row[1] as String, row[2] as int?),
    ]..sort((a, b) => a.name.compareTo(b.name));
    return DocumentFolder(location, files);
  }

  Future<PendingFile> read(FolderDocument doc) async {
    final dir = await (await getTemporaryDirectory()).createTemp('tr-picked-');
    final name = LocalFiles.safeName(doc.name);
    final target = File(p.join(dir.path, name));
    try {
      await channel.invokeMethod<void>('copy', [location, doc.id, target.path]);
      final size = await target.length();
      if (size == 0) throw const ChatError('不能发送空文件', 400);
      return PendingFile(target.path, name, size, ChatApi.newId());
    } catch (_) {
      if (await target.exists()) await target.delete();
      await dir.delete();
      rethrow;
    }
  }
}
