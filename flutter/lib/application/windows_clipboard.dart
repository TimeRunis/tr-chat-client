import 'dart:ui' as ui;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/chat_api.dart';
import '../data/local_files.dart';
import '../domain/models.dart';
import '../domain/timeline.dart';
import 'chat_controller.dart';
import 'desktop_window.dart';

import '../ui/feedback.dart';

/// Only a thumbnail may go to the network. A full file must already be on disk.
Future<void> copyWindowsImage(
  BuildContext context,
  ChatController chat,
  Timeline room,
  Message message,
) async {
  final file = message.file!;
  final cached = await chat.repo.cache?.lookup(room.room, file);
  final bytes = cached != null
      ? await cached.readAsBytes()
      : chat.repo.sentPreview(file) ??
            await chat.thumbnail(room, file, CancelToken());
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw const ChatError('图片解码失败');
      // Older Windows applications expect a bitmap. Avoid a second very
      // large allocation for images above the native clipboard bitmap limit.
      final rgba = image.width * image.height <= 32 * 1024 * 1024
          ? await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba)
          : null;
      if (!chat.repo.owns(room) || room.isRecalled(message.id)) return;
      await DesktopWindow.channel.invokeMethod<void>('copyImage', [
        Uint8List.sublistView(png),
        image.width,
        image.height,
        if (rgba != null) Uint8List.sublistView(rgba),
      ]);
      if (context.mounted && !chat.closed) {
        showFeedback(context, cached == null ? '已复制缩略图' : '已复制原图');
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// Returns false for ordinary text so EditableText can apply its own paste.
Future<bool> pasteWindowsFiles(Future<void> Function(List<String>) send) async {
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
    final paths = data
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList();
    if (paths.isNotEmpty) await send(paths);
    return true;
  }
  return false;
}
