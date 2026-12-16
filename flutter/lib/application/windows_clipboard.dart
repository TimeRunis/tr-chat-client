import 'package:flutter/services.dart';

import '../data/local_files.dart';
import 'desktop_window.dart';

/// Returns false for ordinary text so EditableText can apply its own paste.
Future<bool> pasteWindowsImages(
  Future<void> Function(List<String>) send,
) async {
  final Object? data;
  try {
    data = await DesktopWindow.channel.invokeMethod<Object>('clipboardImages');
  } on MissingPluginException {
    return false;
  }
  if (data is Uint8List) {
    final extension = data.first == 0x42 ? 'bmp' : 'png';
    final image = await LocalFiles.temporary(
      '截图-${DateTime.now().millisecondsSinceEpoch}.$extension',
    );
    try {
      await image.writeAsBytes(data);
      await send([image.path]);
    } finally {
      await LocalFiles.removeTemporary(image);
    }
    return true;
  }
  if (data is List) {
    final paths = data.whereType<String>().where(LocalFiles.isImage).toList();
    if (paths.isNotEmpty) await send(paths);
    return true;
  }
  return false;
}
