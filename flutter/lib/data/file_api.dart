import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'network_client.dart';

typedef UploadStatus = ({String state, String? fileId, Duration? retryAfter});

class FileApi {
  FileApi(
    Uri server,
    Map<String, String> Function() headers, {
    Uri? proxy,
    bool ignoreCertificate = false,
  }) : _dio =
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
  void close() => _dio.close(force: true);

  Duration? _delay(Headers? headers) {
    final seconds = int.tryParse(headers?.value('retry-after') ?? '');
    return seconds == null ? null : Duration(seconds: seconds);
  }

  ChatError _failure(DioException e) {
    if (CancelToken.isCancel(e)) return const ChatError('传输已取消', 499);
    final response = e.response;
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
      'FILE_TOO_LARGE' => '文件超过服务器大小限制，请选择较小的文件',
      'FILE_TYPE_REJECTED' => '服务器不接受此文件类型',
      'FILE_QUOTA' => '附件存储空间不足',
      'FILE_STATE_CONFLICT' => '附件已失效，请重试',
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
      final response = await _dio.put<Json>(
        path,
        data: FormData.fromMap({
          'membershipId': ?membership,
          'file': MultipartFile.fromBytes(
            bytes,
            filename: 'avatar.webp',
            contentType: DioMediaType('image', 'webp'),
          ),
        }),
      );
      final data = response.data?['data'];
      if (data is! Json || data['avatarUrl'] is! String) {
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

  Future<UploadStatus> upload(
    Outgoing item, {
    required bool check,
    required CancelToken token,
    required void Function(double) progress,
  }) async {
    final file = item.file!;
    final room = '/conversations/${item.roomId}';
    try {
      late Response<Json> response;
      if (check) {
        response = await _dio.get<Json>(
          '$room/uploads/${file.uploadId}',
          queryParameters: {'membershipId': item.membership},
          cancelToken: token,
        );
      } else {
        final source = File(file.path);
        if (await source.length() != file.size) {
          throw const ChatError('原文件已更改，请重新选择', 400);
        }
        final data = FormData.fromMap({
          'membershipId': item.membership,
          'clientUploadId': file.uploadId,
          'file': await MultipartFile.fromFile(file.path, filename: file.name),
        });
        response = await _dio.post<Json>(
          '$room/files',
          data: data,
          cancelToken: token,
          onSendProgress: (n, total) {
            if (total > 0) progress(n / total);
          },
        );
      }
      final result = response.data?['data'];
      if (result is! Json || result['state'] is! String) {
        throw const ChatError('无法识别上传结果', 400);
      }
      return (
        state: result['state'] as String,
        fileId: result['fileId'] as String?,
        retryAfter: _delay(response.headers),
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
      final result = await _dio.get<ResponseBody>(
        path,
        options: Options(responseType: ResponseType.stream),
        cancelToken: cancel,
      );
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

  Future<void> download(
    Attachment file,
    File target,
    CancelToken token,
    void Function(double) progress,
  ) async {
    try {
      await _dio.download(
        '/files/${file.id}/content',
        target.path,
        cancelToken: token,
        options: Options(validateStatus: (code) => code == 200),
        onReceiveProgress: (n, total) {
          if (file.size > 0) progress((n / file.size).clamp(0, 1));
        },
      );
      if (await target.length() != file.size) {
        throw const ChatError('文件不完整，请重新下载');
      }
    } on DioException catch (e) {
      throw _failure(e);
    } on FileSystemException {
      throw const ChatError('无法写入本机文件，请检查可用空间', 400);
    }
  }
}
