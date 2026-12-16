import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:mime/mime.dart';

import '../domain/models.dart';

typedef MediaInfo = ({String mime, bool animated});

String mediaMime(String name, [List<int>? header]) {
  if (isPhotoshopDocument(name)) return binaryMediaType;
  final type = lookupMimeType(name, headerBytes: header);
  return switch (type) {
    'image/apng' => 'image/png',
    null => binaryMediaType,
    _ => type,
  };
}

// Probe the bytes that will be uploaded, including files staged without a suffix.
Future<MediaInfo> inspectMedia(File file, String name) async {
  final reader = await file.open();
  try {
    final header = await reader.read(64);
    final mime = mediaMime(name, header);
    final animated = switch (mime) {
      'image/webp' =>
        header.length >= 21 &&
            String.fromCharCodes(header, 12, 16) == 'VP8X' &&
            header[20] & 2 != 0,
      'image/png' => await _animatedPng(reader),
      'image/gif' => await _multipleFrames(file),
      _ => false,
    };
    return (mime: mime, animated: animated);
  } finally {
    await reader.close();
  }
}

Future<bool> _animatedPng(RandomAccessFile file) async {
  // acTL precedes the first IDAT. Skip metadata without reading pixel data.
  var position = 8;
  while (position < await file.length()) {
    await file.setPosition(position);
    final chunk = await file.read(12);
    if (chunk.length != 12) break;
    final type = String.fromCharCodes(chunk, 4, 8);
    final data = ByteData.sublistView(chunk);
    if (type == 'acTL') return data.getUint32(8) > 1;
    if (type == 'IDAT' || type == 'IEND') break;
    position += data.getUint32(0) + 12;
  }
  return false;
}

Future<bool> _multipleFrames(File file) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  ui.Codec? codec;
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    codec = await descriptor.instantiateCodec();
    return codec.frameCount > 1;
  } catch (_) {
    return false;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
