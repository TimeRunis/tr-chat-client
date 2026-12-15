import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'chat_api.dart';
import 'media_info.dart';

typedef _Frame = ({Uint8List data, int ms});
typedef _Pixels = ({
  int width,
  int height,
  List<_Frame> frames,
  int repeats,
  int sourceSize,
});

Uint8List _encode(_Pixels pixels) {
  img.Image? image;
  for (final frame in pixels.frames) {
    final part = img.Image.fromBytes(
      width: pixels.width,
      height: pixels.height,
      numChannels: 4,
      bytes: frame.data.buffer,
      bytesOffset: frame.data.offsetInBytes,
    )..frameDuration = frame.ms;
    if (image == null) {
      image = part..loopCount = pixels.repeats;
    } else {
      image.addFrame(part);
    }
  }
  final encoded = img.encodeWebP(
    image!,
    lossless: false,
    quality: 82,
    method: 2,
  );
  if (encoded.length <= pixels.sourceSize) return encoded;
  // Limit extra work to one pass while retaining a quality floor.
  final smaller = img.encodeWebP(
    image,
    lossless: false,
    quality: 72,
    method: 2,
  );
  return smaller.length < encoded.length ? smaller : encoded;
}

/// Retain enough resolution for zooming while bounding the editor's memory.
/// The editor owns the returned image until the crop route has disappeared.
Future<ui.Image> decodeAvatar(File file) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    if ((await inspectMedia(file, file.path)).animated) {
      throw const ChatError('头像需要静态图片，请重新选择', 400);
    }
    buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = math.max(descriptor.width, descriptor.height);
    final scale = math.min(1.0, 3072 / longest);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    if (codec.frameCount != 1) {
      throw const ChatError('头像需要静态图片，请重新选择', 400);
    }
    return (await codec.getNextFrame()).image;
  } on ChatError {
    rethrow;
  } catch (_) {
    throw const ChatError('无法读取头像，请选择其他图片', 400);
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<Uint8List> encodeAvatar(ui.Image image, ui.Rect region) async {
  const side = 512;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    region,
    ui.Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  ui.Image? cropped;
  try {
    cropped = await picture.toImage(side, side);
    final pixels = (await cropped.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!;
    return await compute(_encode, (
      width: side,
      height: side,
      frames: [(data: Uint8List.sublistView(pixels), ms: 0)],
      repeats: 0,
      sourceSize: pixels.lengthInBytes,
    ));
  } finally {
    cropped?.dispose();
    picture.dispose();
  }
}

// Decode with the platform codecs for EXIF orientation and HEIC support.
// Only move scaled pixels to the worker, never write to the source image.
Future<Uint8List> compressedWebP(File source, {bool avatar = false}) async {
  if (avatar) {
    final image = await decodeAvatar(source);
    try {
      final side = math.min(image.width, image.height).toDouble();
      return await encodeAvatar(
        image,
        ui.Rect.fromLTWH(
          (image.width - side) / 2,
          (image.height - side) / 2,
          side,
          side,
        ),
      );
    } finally {
      image.dispose();
    }
  }
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromFilePath(source.path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = math.max(descriptor.width, descriptor.height);
    final scale = math.min(1, 2048 / longest);
    final width = math.max(1, (descriptor.width * scale).round());
    final height = math.max(1, (descriptor.height * scale).round());
    codec = await descriptor.instantiateCodec(
      targetWidth: width,
      targetHeight: height,
    );
    if (width * height * codec.frameCount > 16000000 ||
        codec.frameCount > 500) {
      throw const ChatError('动图较大，请勾选「原图上传」保留完整动画', 400);
    }
    final frames = <_Frame>[];
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      try {
        final bytes = (await frame.image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!;
        frames.add((
          data: Uint8List.sublistView(bytes),
          ms: frame.duration.inMilliseconds,
        ));
      } finally {
        frame.image.dispose();
      }
    }
    return await compute(_encode, (
      width: width,
      height: height,
      frames: frames,
      sourceSize: buffer.length,
      repeats: codec.repetitionCount < 0 ? 0 : codec.repetitionCount + 1,
    ));
  } on ChatError {
    rethrow;
  } catch (_) {
    throw const ChatError('图片压缩失败，请检查格式或勾选「原图上传」', 400);
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
