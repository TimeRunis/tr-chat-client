import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'image_upload.dart';
import 'local_thumbnail.dart';
import 'media_info.dart';

extension PendingMedia on PendingFile {
  FileCategory get category =>
      mediaType ??
      (LocalFiles.isImage(name)
          ? FileCategory.image
          : LocalFiles.isVideo(name)
          ? FileCategory.video
          : FileCategory.file);

  Future<void> loadThumbnail() async {
    if (thumbnail != null || category == FileCategory.file) return;
    try {
      final bytes = await localThumbnail(
        File(path),
        video: category == FileCategory.video,
      );
      if (bytes != null && bytes.isNotEmpty) thumbnail = bytes;
    } on Exception {
      // Unsupported codecs must not prevent sending the original.
    }
  }
}

class LocalFiles {
  static bool get mobile => Platform.isAndroid || Platform.isIOS;

  static Future<List<String>> chooseFiles() async => [
    for (final file in await openFiles(confirmButtonText: '选择文件')) file.path,
  ];

  static Future<List<String>> chooseMedia() async => [
    for (final file in await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: '图片和视频',
          extensions: [
            for (final extension in _images) extension.substring(1),
            'mp4',
            'm4v',
            'mov',
            'webm',
            'avi',
            'mkv',
            '3gp',
            'mpeg',
            'mpg',
          ],
        ),
      ],
      confirmButtonText: '选择媒体',
    ))
      file.path,
  ];

  static Future<File?> chooseAvatar() async {
    final selected = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: '图片',
          extensions: [for (final extension in _images) extension.substring(1)],
        ),
      ],
      confirmButtonText: '选择头像',
    );
    return selected == null ? null : File(selected.path);
  }

  static Future<PendingFile> prepareDrop(
    String path, {
    required bool original,
    Directory? support,
  }) async {
    final file = File(path);
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.directory) {
      throw const ChatError('暂不支持发送文件夹，请选择文件', 400);
    }
    if (stat.type != FileSystemEntityType.file) {
      throw const ChatError('无法读取所选文件', 400);
    }
    if (stat.size == 0) throw const ChatError('不能发送空文件', 400);
    final name = p.basename(path);
    return prepare(
      file,
      name,
      compress: !original && isImage(name),
      support: support,
    );
  }

  static Future<PendingFile?> pick() async {
    final path = mobile
        ? await FlutterFileDialog.pickFile(params: const OpenFileDialogParams())
        : (await openFile())?.path;
    if (path == null) return null;
    final size = await File(path).length();
    if (size == 0) {
      await release(path);
      throw const ChatError('不能发送空文件', 400);
    }
    final info = await inspectMedia(File(path), p.basename(path));
    return PendingFile(
      path,
      p.basename(path),
      size,
      ChatApi.newId(),
      mime: info.mime,
      isAnimated: info.animated,
    );
  }

  static const _images = {
    '.png',
    '.apng',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
    '.heic',
    '.heif',
    '.avif',
  };

  static bool isImage(String name) =>
      _images.contains(p.extension(name).toLowerCase());

  static bool isVideo(String name) => const {
    '.mp4',
    '.m4v',
    '.mov',
    '.webm',
    '.avi',
    '.mkv',
    '.3gp',
    '.mpeg',
    '.mpg',
  }.contains(p.extension(name).toLowerCase());

  // Stage an immutable upload for retries independently of the media library.
  static Future<PendingFile> prepare(
    File source,
    String name, {
    required bool compress,
    FileCategory? mediaType,
    Uint8List? thumbnail,
    Directory? support,
  }) async {
    final root = support ?? await getApplicationSupportDirectory();
    final dir = await Directory(p.join(root.path, 'outgoing'))
        .create(recursive: true);
    // Retain a recognized video suffix so desktop decoders also work when
    // retrying after the original picker file is no longer available.
    final suffix = isVideo(name) ? p.extension(name).toLowerCase() : '';
    final target = File(p.join(dir.path, '${ChatApi.newId()}$suffix'));
    try {
      final info = await inspectMedia(source, name);
      var document =
          mediaType == FileCategory.file || isPhotoshopDocument(name);
      var resolvedMediaType = mediaType;
      var resolvedMime = info.mime;
      Uint8List? encoded;
      // Some native PNG decoders expose only the default APNG frame.
      if (compress &&
          !document &&
          !(info.mime == 'image/png' && info.animated)) {
        try {
          encoded = await compressedWebP(source);
        } on ChatError {
          // Decoding can fail because a valid animated image exceeds the
          // compression budget. Keep its original bytes and classify it from
          // its signature so the message still uses an image bubble.
          final detectedMime = await sniffMediaMime(source);
          if (detectedMime?.startsWith('image/') == true) {
            resolvedMediaType = FileCategory.image;
            resolvedMime = detectedMime!;
          } else {
            document = true;
          }
        }
      }
      if (encoded != null) {
        await target.writeAsBytes(encoded, flush: true);
        name = p.setExtension(name, '.webp');
      } else {
        await source.copy(target.path);
      }
      final size = await target.length();
      if (size == 0) throw const ChatError('不能发送空文件', 400);
      final upload = PendingFile(
        target.path,
        safeName(name),
        size,
        ChatApi.newId(),
        mediaType: document ? FileCategory.file : resolvedMediaType,
        mime: document
            ? binaryMediaType
            : encoded != null
            ? 'image/webp'
            : resolvedMime,
        isAnimated: encoded != null
            ? (await inspectMedia(target, name)).animated
            : !document && info.animated,
      );
      upload.thumbnail = document ? null : thumbnail;
      await upload.loadThumbnail();
      return upload;
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  // Only remove app-owned staging files and temporary picker copies.
  static Future<void> release(String? path) async {
    if (path == null) return;
    try {
      final dir = File(path).parent;
      if (p.basename(dir.path) == 'outgoing' &&
          RegExp(r'^[a-f0-9-]{36}$')
              .hasMatch(p.basenameWithoutExtension(path)) &&
          (p.extension(path).isEmpty || isVideo(path)) &&
          p.equals(
            dir.parent.path,
            (await getApplicationSupportDirectory()).path,
          )) {
        await File(path).delete();
        return;
      }
      final folder = p.basename(dir.path);
      if (!folder.startsWith('tr-picked-') &&
          !(Platform.isAndroid && folder.startsWith('file_dialog-'))) {
        return;
      }
      final temp = await getTemporaryDirectory();
      if (!p.equals(dir.parent.path, temp.path)) return;
      await File(path).delete();
      await dir.delete();
    } on Exception {
      /* Android may already have evicted this file. */
    }
  }

  static String safeName(String name) {
    final clean = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim()
        .replaceFirst(RegExp(r'[. ]+$'), '');
    if (clean.isEmpty) return 'file';
    if (RegExp(
      r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
      caseSensitive: false,
    ).hasMatch(clean)) {
      return '_$clean';
    }
    return clean;
  }

  static Future<File> temporary(String name) async {
    final folder = await (await getTemporaryDirectory()).createTemp(
      'tr-attachment-',
    );
    return File(p.join(folder.path, safeName(name)));
  }

  static Future<void> removeTemporary(File file) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        if (await file.exists()) await file.delete();
        if (await file.parent.exists()) await file.parent.delete();
        return;
      } on FileSystemException {
        // A platform player can release its file handle asynchronously.
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  static Future<bool> save(File source, String filename) async {
    final name = safeName(filename);
    if (mobile) {
      return await FlutterFileDialog.saveFile(
            params: SaveFileDialogParams(
              sourceFilePath: source.path,
              fileName: name,
            ),
          ) !=
          null;
    }
    final location = await getSaveLocation(suggestedName: name);
    if (location == null) return false;
    await source.copy(location.path);
    return true;
  }
}
