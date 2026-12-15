import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:path/path.dart' as p;

/// Shared by outgoing media, desktop library tiles and offline previews.
Future<Uint8List?> localThumbnail(File file, {required bool video}) async {
  if (video) {
    return FcNativeVideoThumbnail().saveThumbnailToBytes(
      srcFile: p.normalize(file.absolute.path),
      width: 480,
      height: 480,
      quality: 82,
    );
  }
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  return _frame(buffer);
}

Future<Uint8List> firstFrame(Uint8List bytes) async =>
    await _frame(await ui.ImmutableBuffer.fromUint8List(bytes)) ?? bytes;

Future<Uint8List?> _frame(ui.ImmutableBuffer buffer) async {
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      if (w <= 480 && h <= 480) return const ui.TargetImageSize();
      return w > h
          ? const ui.TargetImageSize(width: 480)
          : const ui.TargetImageSize(height: 480);
    },
  );
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      return data == null ? null : Uint8List.sublistView(data);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
