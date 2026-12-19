import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'chunk_upload.dart';
import 'media_info.dart';
import 'network_client.dart';

typedef UploadStatus = ({String state, String? fileId, Duration? retryAfter});

class FileApi {
  FileApi(
    Uri server,
    Map<String, String> Function() headers, {
    Uri? proxy,
    bool ignoreCertificate = false,
  }) : _storage =
           Dio(
               BaseOptions(
                 followRedirects: false,
                 connectTimeout: const Duration(seconds: 10),
                 sendTimeout: const Duration(minutes: 2),
                 receiveTimeout: const Duration(minutes: 2),
               ),
             )
             ..httpClientAdapter = IOHttpClientAdapter(
               createHttpClient: () => networkClient(server, proxy: proxy),
             ),
       _dio =
           Dio(
               BaseOptions(
                 baseUrl: '$server/api/v1',
                 followRedirects: false,
                 connectTimeout: const Duration(seconds: 10),
                 sendTimeout: const Duration(minutes: 2),
                 receiveTimeout: const Duration(minutes: 2),
               ),
             )
             ..httpClientAdapter = IOHttpClientAdapter(
               createHttpClient: () => networkClient(
                 server,
                 proxy: proxy,
                 ignoreCertificate: ignoreCertificate,
               )..idleTimeout = const Duration(seconds: 3),
             )
             ..interceptors.add(
               InterceptorsWrapper(
                 onRequest: (options, handler) {
                   options.headers.addAll(headers());
                   handler.next(options);
                 },
               ),
             );
  final Dio _dio;
  final Dio _storage;
  void close() {
    _dio.close(force: true);
    _storage.close(force: true);
  }

  Duration? _delay(Headers? headers) {
    final seconds = int.tryParse(headers?.value('retry-after') ?? '');
    return seconds == null ? null : Duration(seconds: seconds);
  }

  ChatError _failure(DioException e) {
    if (CancelToken.isCancel(e)) return const ChatError('传输已取消', 499);
    final response = e.response;
    if (e.requestOptions.uri.scheme == 'https' &&
        e.requestOptions.baseUrl.isEmpty) {
      return ChatError('远程存储传输失败，请重试', 503, _delay(response?.headers));
    }
    dynamic data = response?.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        data = null;
      }
    }
    final code = data is Map ? data['code'] as String? : null;
    final message = switch (code) {
      'AVATAR_DIMENSIONS_INVALID' => '头像必须为 512 × 512 像素',
      'UPLOAD_PENDING' => '文件正在处理，请稍后重试',
      'FILE_TOO_LARGE' => '文件超过服务器大小限制，请选择较小的文件',
      'FILE_TYPE_REJECTED' => '服务器不接受此文件类型',
      'FILE_QUOTA' => '附件存储空间不足',
      'FILE_STATE_CONFLICT' => '附件已失效，请重试',
      'FILE_INVALID' => '附件已失效',
      'MEMBERSHIP_INVALID' => '加入身份已失效，请刷新会话',
      'GROUP_FORBIDDEN' => '只有群主和管理员可以修改群头像',
      'STORAGE_UNAVAILABLE' => '文件存储暂时不可用',
      'IDEMPOTENCY_CONFLICT' => '文件已更改，请重新选择',
      _ =>
        response?.statusCode == 404
            ? '文件已失效或无权访问'
            : data is Map && data['message'] is String
            ? data['message'] as String
            : '传输失败，请检查网络后重试',
    };
    return ChatError(
      message,
      response?.statusCode ?? 0,
      _delay(response?.headers),
      code,
    );
  }

  Future<Person> uploadAvatar(Uint8List bytes) async =>
      Person.fromJson(await _putAvatar('/users/me/avatar', bytes));

  Future<Conversation> uploadGroupAvatar(
    Conversation room,
    Uint8List bytes,
  ) async => Conversation.fromJson(
    await _putAvatar(
      '/conversations/${room.id}/avatar',
      bytes,
      membership: room.membership,
    ),
  );

  Future<Json> _putAvatar(
    String path,
    Uint8List bytes, {
    String? membership,
  }) async {
    try {
      final data = await ChunkUpload(_dio, _storage, CancelToken(), null).run(
        '$path/uploads',
        {
          'clientUploadId': ChatApi.newId(),
          'membershipId': ?membership,
          'size': '${bytes.length}',
          'mediaType': 'image/webp',
        },
        bytes.length,
        (start, end) => Stream.value(Uint8List.sublistView(bytes, start, end)),
      );
      if (data['avatarUrl'] is! String) {
        throw const ChatError('头像上传结果不完整', 400);
      }
      return data;
    } on DioException catch (e) {
      throw _failure(e);
    }
  }

  Future<Uint8List> avatar(String url) {
    if (!RegExp(
      r'^/api/v1/(?:users|conversations)/[0-9]+/avatar(?:\?v=[0-9]+)?$',
    ).hasMatch(url)) {
      throw const ChatError('无效的头像地址', 400);
    }
    return _preview(url.substring('/api/v1'.length), CancelToken());
  }

  // A staged file can be retried or polled several times under the same ID.
  // Keep the digest only while the pending upload is alive.
  final _uploadHashes =
      Expando<({String id, DateTime modified, String digest})>();

  Future<String> _uploadHash(
    PendingFile file,
    File source,
    CancelToken token,
  ) async {
    void checkCancelled() {
      if (token.isCancelled) throw const ChatError('上传已取消', 499);
    }

    checkCancelled();
    final stat = await source.stat();
    const changed = ChatError('原文件已更改，请重新选择', 400);
    if (stat.type != FileSystemEntityType.file || stat.size != file.size) {
      throw changed;
    }
    final previous = _uploadHashes[file];
    if (previous != null && previous.id == file.uploadId) {
      if (previous.modified != stat.modified) throw changed;
      return previous.digest;
    }

    // Always hash the entire staged payload, even when resuming at an offset.
    final bytes = source.openRead().map((chunk) {
      checkCancelled();
      return chunk;
    });
    final digest = (await sha256.bind(bytes).first).toString();
    checkCancelled();
    if (await source.lastModified() != stat.modified) throw changed;
    _uploadHashes[file] = (
      id: file.uploadId,
      modified: stat.modified,
      digest: digest,
    );
    return digest;
  }

  Future<UploadStatus> upload(
    Outgoing item, {
    required bool check,
    required CancelToken token,
    required void Function(double) progress,
  }) async {
    final file = item.file!;
    final room = '/conversations/${item.roomId}';
    try {
      final source = File(file.path);
      final result = await ChunkUpload(_dio, _storage, token, progress).run(
        '$room/uploads',
        {
          'clientUploadId': file.uploadId,
          'membershipId': item.membership,
          'name': file.name,
          'size': '${file.size}',
          'mediaType': file.mime ?? mediaMime(file.name),
          'isAnimated': file.isAnimated,
          'sha256': await _uploadHash(file, source, token),
        },
        file.size,
        (start, end) async* {
          if (await source.length() != file.size) {
            throw const ChatError('原文件已更改，请重新选择', 400);
          }
          yield* source
              .openRead(start, end)
              .map(
                (bytes) =>
                    bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
              );
        },
      );
      if (result['state'] is! String) {
        throw const ChatError('无法识别上传结果', 400);
      }
      return (
        state: result['state'] as String,
        fileId: result['fileId'] as String?,
        retryAfter: null,
      );
    } on DioException catch (e) {
      throw _failure(e);
    } on FileSystemException {
      throw const ChatError('无法读取原文件，请重新选择', 400);
    }
  }

  // Leave transfer capacity for opening originals while browsing a long list.
  final _slots = Queue<Completer<void>>();
  int _active = 0;
  Future<Uint8List> thumbnail(String id, CancelToken cancel) =>
      _preview('/files/$id/thumbnail', cancel);
  Future<Uint8List> _preview(String path, CancelToken cancel) async {
    if (_active >= 2) {
      final wait = Completer<void>();
      _slots.addLast(wait);
      await wait.future;
    } else {
      _active++;
    }
    try {
      for (var attempt = 0; ; attempt++) {
        if (cancel.isCancelled) throw const ChatError('传输已取消', 499);
        try {
          return await _readThumbnail(path, cancel);
        } on ChatError catch (e) {
          if (e.status != 503 || attempt > 0) rethrow;
          await Future.any([
            cancel.whenCancel,
            Future<void>.delayed(e.retryAfter ?? const Duration(seconds: 1)),
          ]);
        }
      }
    } finally {
      if (_slots.isEmpty) {
        _active--;
      } else {
        _slots.removeFirst().complete();
      }
    }
  }

  Future<Uint8List> _readThumbnail(String path, CancelToken cancel) async {
    try {
      final result = await _read(path, cancel);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in result.data!.stream) {
        if (bytes.length + chunk.length > 8 * 1024 * 1024) {
          throw const ChatError('缩略图过大', 413);
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } on DioException catch (e) {
      throw _failure(e);
    }
  }

  Future<Response<ResponseBody>> _read(
    String path,
    CancelToken token, {
    int offset = 0,
  }) async {
    Future<Response<ResponseBody>> get(Dio client, String url) =>
        client.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'Accept-Encoding': 'identity',
              if (offset > 0) 'Range': 'bytes=$offset-',
            },
            validateStatus: (code) =>
                code == 200 ||
                (offset > 0 && (code == 206 || code == 416)) ||
                code == 302,
          ),
          cancelToken: token,
        );
    var result = await get(_dio, path);
    for (var i = 0; result.statusCode == 302; i++) {
      await result.data!.stream.drain<void>();
      if (i >= 3) throw const ChatError('重定向次数过多', 400);
      final next = storageUri(result.headers.value('location'));
      result = await get(_storage, next.toString());
    }
    return result;
  }

  /// Check the stream only if the message has a hash to compare against.
  /// A complete partial file still needs local verification.
  Future<String?> download(
    Attachment file,
    File target,
    CancelToken token,
    void Function(double) progress,
  ) => _download(
    '/files/${file.id}/content',
    file.size,
    target,
    token,
    progress,
    hashContents: file.contentHash != null,
  );

  Future<void> downloadSticker(Sticker sticker, File target) => _download(
    '/stickers/${Uri.encodeComponent(sticker.id)}/content',
    sticker.size,
    target,
    CancelToken(),
    (_) {},
  );

  Future<String?> _download(
    String path,
    int size,
    File target,
    CancelToken token,
    void Function(double) progress, {
    bool hashContents = false,
  }) async {
    try {
      var offset = await target.exists() ? await target.length() : 0;
      if (offset == size && offset > 0) return null;
      if (offset > size) offset = 0;
      if (offset > 0) progress(offset / size);
      String? digest;
      ByteConversionSink startHash() => sha256.startChunkedConversion(
        ChunkedConversionSink<Digest>.withCallback(
          (values) => digest = values.single.toString(),
        ),
      );
      var hash = hashContents ? startHash() : null;
      // Read the saved prefix before opening the HTTP stream so a large
      // partial file cannot stall the connection or buffer the response.
      if (hash != null && offset > 0) {
        await for (final chunk in target.openRead(0, offset)) {
          if (token.isCancelled) throw const ChatError('传输已取消', 499);
          hash.add(chunk);
        }
      }
      var result = await _read(path, token, offset: offset);
      if (result.statusCode == 416) {
        await result.data!.stream.drain<void>();
        result = await _read(path, token);
      }
      if (result.statusCode == 206) {
        final range = result.headers.value('content-range');
        if (range != 'bytes $offset-${size - 1}/$size') {
          await result.data!.stream.listen(null).cancel();
          throw const ChatError('续传文件范围不匹配', 409);
        }
      } else if (offset > 0) {
        // The server returned the full body. Discard the partial's hash.
        if (hash != null) hash = startHash();
        progress(0);
        offset = 0;
      }
      final sink = target.openWrite(
        mode: offset == 0 ? FileMode.write : FileMode.append,
      );
      try {
        await sink.addStream(
          result.data!.stream.map((chunk) {
            offset += chunk.length;
            if (offset > size) throw const ChatError('文件大小不匹配', 409);
            hash?.add(chunk);
            progress(offset / size);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (offset != size || await target.length() != size) {
        throw const ChatError('文件不完整，请重新下载');
      }
      hash?.close();
      return digest;
    } on DioException catch (e) {
      throw _failure(e);
    } on FileSystemException {
      throw const ChatError('无法写入本机文件，请检查可用空间', 400);
    } on IOException {
      throw const ChatError('下载中断，请重试');
    }
  }
}
