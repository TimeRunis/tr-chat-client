import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'network_client.dart';

/// Only the application endpoint and its JSON body survive retries.
/// A temporary storage URL is scoped to one transfer attempt.
class ChunkUpload {
  ChunkUpload(this.chat, this.storage, this.token, this.progress);
  final Dio chat, storage;
  final CancelToken token;
  final void Function(double)? progress;
  static const invalid = ChatError('服务器返回的上传参数无效', 400);

  String _path(dynamic value, String prefix) {
    if (value is! String ||
        !value.startsWith('/api/v1$prefix/') ||
        value.contains('..') ||
        value.contains('\\')) {
      throw invalid;
    }
    return value.substring('/api/v1'.length);
  }

  Json _result(Response<Json> response) {
    final result = response.data?['data'];
    if (result is! Json) throw invalid;
    return result;
  }

  Future<void> _pause(DioException error, int attempt) async {
    final seconds = int.tryParse(
      error.response?.headers.value('retry-after') ?? '',
    );
    await Future.any([
      token.whenCancel,
      Future<void>.delayed(Duration(seconds: seconds ?? (1 << attempt))),
    ]);
    if (token.isCancelled) throw token.cancelError!;
  }

  Future<Json> run(
    String path,
    Json body,
    int size,
    Stream<Uint8List> Function(int, int) read,
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final plan = _result(
          await chat.post<Json>(path, data: body, cancelToken: token),
        );
        if (plan['state'] != 'uploading') return plan;
        final prefix = '$path/${body['clientUploadId']}';
        final start = int.tryParse('${plan['offset']}');
        if (start == null || start < 0 || start > size) throw invalid;
        if (start < size) {
          final ready = await _send(plan, prefix, start, size, read);
          if (ready != null) return ready;
        }
        final complete = _path(plan['completeUrl'], prefix);
        for (var retry = 0; ; retry++) {
          try {
            return _result(await chat.post<Json>(complete, cancelToken: token));
          } on DioException catch (e) {
            if (retry >= 3 || _code(e) != 'UPLOAD_PENDING') rethrow;
            await _pause(e, retry);
          }
        }
      } on DioException catch (e) {
        if (attempt >= 2 || CancelToken.isCancel(e)) rethrow;
        final mismatch = _code(e) == 'UPLOAD_OFFSET_MISMATCH';
        final status = e.response?.statusCode;
        if (!mismatch &&
            status != null &&
            status != 503 &&
            status != 429 &&
            _code(e) != 'UPLOAD_PENDING') {
          rethrow;
        }
        if (!mismatch) await _pause(e, attempt);
      }
    }
  }

  String? _code(DioException e) {
    final data = e.response?.data;
    return data is Map && data['code'] is String ? data['code'] : null;
  }

  Future<Json?> _send(
    Json plan,
    String prefix,
    int offset,
    int size,
    Stream<Uint8List> Function(int, int) read,
  ) async {
    final direct = plan['transferMode'] == 'direct';
    final chunk = int.tryParse('${plan['chunkSize']}');
    if ((!direct && plan['transferMode'] != 'proxy') ||
        plan['method'] != 'PUT' ||
        chunk == null ||
        chunk <= 0) {
      throw invalid;
    }
    final url = direct
        ? storageUri(plan['uploadUrl']).toString()
        : _path(plan['uploadUrl'], prefix);
    while (offset < size) {
      final length = math.min(chunk, size - offset);
      final end = offset + length;
      if (direct && end < size && length % (320 * 1024) != 0) throw invalid;
      progress?.call(offset / size);
      final response = await (direct ? storage : chat).put<Json>(
        url,
        data: read(offset, end),
        cancelToken: token,
        options: Options(
          contentType: 'application/octet-stream',
          headers: {
            'Content-Length': length,
            'Content-Range': 'bytes $offset-${end - 1}/$size',
          },
        ),
        onSendProgress: (n, _) => progress?.call((offset + n) / size),
      );
      if (response.statusCode == 202) {
        final next = response.data?['nextExpectedRanges'];
        final value = direct
            ? (next is List && next.isNotEmpty
                  ? '${next.first}'.split('-').first
                  : null)
            : (response.data?['data']?['offset'] ??
                  response.headers.value('Upload-Offset'));
        final position = int.tryParse('$value');
        if (position == null || position <= offset || position > size) {
          throw invalid;
        }
        offset = position;
        continue;
      }
      if (end != size ||
          !(response.statusCode == 200 ||
              direct && response.statusCode == 201)) {
        throw invalid;
      }
      progress?.call(1);
      return direct ? null : _result(response);
    }
    return null;
  }
}
