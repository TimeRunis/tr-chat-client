import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'local_files.dart';
import 'local_thumbnail.dart';
import 'media_info.dart';

class LocalMedia {
  LocalMedia.asset(AssetEntity value)
    : asset = value,
      path = null,
      id = value.id,
      video = value.type == AssetType.video;
  LocalMedia.desktop(File value)
    : asset = null,
      path = value,
      id = value.path,
      video = !LocalFiles.isImage(value.path);
  final String id;
  final bool video;
  final File? path;
  final AssetEntity? asset;
  int? get seconds => asset?.duration;
  Future<Uint8List?> thumbnail() async => asset == null
      ? localThumbnail(path!, video: video)
      : asset!.thumbnailDataWithSize(
          const ThumbnailSize.square(360),
          quality: 85,
        );

  Future<File> source() async {
    final file = path ?? await asset!.originFile;
    if (file == null || !await file.exists()) {
      throw const ChatError('无法读取所选媒体，请检查相册权限', 400);
    }
    return file;
  }

  // OS thumbnails discard animation. Only inspect likely formats and never
  // fetch a full-resolution cloud asset while browsing the grid.
  Future<File?> animatedSource() async {
    if (video) return null;
    final name = path?.path ?? asset?.title ?? '';
    final guessed = mediaMime(name);
    final mime =
        asset?.mimeType ??
        (guessed == 'application/octet-stream'
            ? await asset?.mimeTypeAsync
            : guessed);
    const formats = {'image/gif', 'image/webp', 'image/png', 'image/apng'};
    if (!formats.contains(mime) && !formats.contains(guessed)) {
      return null;
    }
    if (Platform.isIOS &&
        asset != null &&
        !await asset!.isLocallyAvailable(isOrigin: true)) {
      return null;
    }
    final file = await source();
    return (await inspectMedia(file, name)).animated ? file : null;
  }

  Future<PendingFile> prepare(bool original) async {
    final file = await source();
    final name = await asset?.titleAsync;
    final upload = await LocalFiles.prepare(
      file,
      name == null || name.isEmpty ? p.basename(file.path) : name,
      compress: !video && !original,
      mediaType: video ? FileCategory.video : FileCategory.image,
    );
    if (upload.category != FileCategory.file &&
        upload.thumbnail == null &&
        asset != null) {
      try {
        upload.thumbnail = await thumbnail();
      } on Exception {
        // A local preview is optional for formats the OS cannot decode.
      }
    }
    return upload;
  }
}

class MediaAlbum {
  MediaAlbum(this.name, this.load, {required this.count});
  final String name;
  final Future<int> Function() count;
  final Future<List<LocalMedia>> Function(int page, int size) load;
}

class MediaLibrary {
  MediaLibrary({this.imagesOnly = false});
  final bool imagesOnly;
  RequestType get type => imagesOnly ? RequestType.image : RequestType.common;
  bool denied = false, limited = false;
  bool get desktop => !LocalFiles.mobile;

  static PMFilter recentOrder({required bool android}) {
    // Sort the whole library before paging. A media rescan can give years of
    // old photos the same recent import time. Screenshots may lack EXIF.
    final filter = AdvancedCustomFilter();
    if (android) {
      filter
        ..addOrderBy(column: CustomColumns.android.modifiedDate, isAsc: false)
        ..addOrderBy(column: CustomColumns.android.dateTaken, isAsc: false)
        ..addOrderBy(column: CustomColumns.android.id, isAsc: false);
    } else {
      filter
        ..needTitle = true
        ..addOrderBy(column: CustomColumns.darwin.createDate, isAsc: false);
    }
    return filter;
  }

  Future<List<MediaAlbum>> albums() async {
    if (desktop) {
      final home =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      final dirs = <Directory>[];
      if (home != null) {
        for (final name in ['Pictures', 'Videos', 'Movies']) {
          final dir = Directory(p.join(home, name));
          if (await dir.exists()) dirs.add(dir);
        }
      }
      return [_folders(imagesOnly ? '图片' : '图片和视频', dirs)];
    }
    final permission = await PhotoManager.requestPermissionExtend(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(type: type, mediaLocation: false),
      ),
    );
    denied = !permission.hasAccess;
    limited = permission == PermissionState.limited;
    if (denied) return [];
    final list = await PhotoManager.getAssetPathList(
      type: type,
      filterOption: recentOrder(android: Platform.isAndroid),
    );
    final recent = list.where((album) => album.isAll);
    final folders = list.where((album) => !album.isAll);
    return [
      for (final album in recent.followedBy(folders))
        MediaAlbum(
          album.isAll ? '最近项目' : album.name,
          count: () => album.assetCountAsync,
          (page, size) async => (await album.getAssetListPaged(
            page: page,
            size: size,
          )).map(LocalMedia.asset).toList(),
        ),
    ];
  }

  Future<void> settings() async {
    if (limited) {
      await PhotoManager.presentLimited(type: type);
    } else {
      await PhotoManager.openSetting();
    }
  }

  MediaAlbum _folders(String title, List<Directory> dirs) {
    final items = <({File file, DateTime date})>[];
    return MediaAlbum(
      title,
      (page, size) async => items
          .skip(page * size)
          .take(size)
          .map((v) => LocalMedia.desktop(v.file))
          .toList(),
      count: () async {
        items.clear();
        for (final dir in dirs) {
          await for (final file in dir.list(followLinks: false)) {
            if (file is File &&
                (LocalFiles.isImage(file.path) ||
                    (!imagesOnly && LocalFiles.isVideo(file.path)))) {
              items.add((file: file, date: (await file.stat()).modified));
            }
          }
        }
        items.sort((a, b) => b.date.compareTo(a.date));
        return items.length;
      },
    );
  }
}
