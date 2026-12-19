import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/app_update.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chunk_upload.dart';
import 'package:tr_chat/data/file_api.dart';
import 'package:tr_chat/data/network_client.dart';
import 'package:tr_chat/domain/models.dart';

void main() {
  test('stable release chooses a verified platform asset and compares semantic versions', () async {
    final bytes = utf8.encode('update');
    final data = {
      'tag_name': 'v0.10.0',
      'assets': [
        for (final name in [
          'tablet.apk',
          'app-release.apk',
          'tr-chat-setup.exe',
          'tr-chat-setup.msi',
          'tr-chat-0.10.0-windows-arm64.zip',
          'tr-chat-0.9.2-windows-x64.zip',
          'tr-chat-0.10.0-windows-x64.zip',
        ])
          {
            'name': name,
            'size': bytes.length,
            'digest': 'sha256:${sha256.convert(bytes)}',
            'browser_download_url': '$releases/download/v0.10.0/$name',
          },
      ],
    };
    final update = AppUpdate.parse(
      data,
      platform: 'android',
      current: '0.9.2',
    )!;
    expect(update.installer!.url.path, endsWith('app-release.apk'));
    expect(
      AppUpdate.parse(
        data,
        platform: 'android',
        tablet: true,
        current: '0.9.2',
      )!.installer!.url.path,
      endsWith('tablet.apk'),
    );
    expect(
      AppUpdate.parse(
        data,
        platform: 'windows',
        current: '0.9.2',
      )!.installer!.url.pathSegments.last,
      'tr-chat-0.10.0-windows-x64.zip',
    );
    expect(
      AppUpdate.parse(data, platform: 'ios', current: '0.9.2')!.installer,
      isNull,
    );
    expect(
      AppUpdate.parse(data, platform: 'android', current: '0.10.0'),
      isNull,
    );
    expect(
      AppUpdate.parse(
        {...data, 'prerelease': true},
        platform: 'android',
        current: '0.9.2',
      ),
      isNull,
    );
    final dir = await Directory.systemTemp.createTemp('tr-verify-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File('${dir.path}/bytes').writeAsBytes(bytes);
    expect(await UpdateService.verified(file, update.installer!), isTrue);
    await file.writeAsString('UPDATE');
    expect(await UpdateService.verified(file, update.installer!), isFalse);
  });

  test('redirects and direct uploads require HTTPS and never receive chat credentials', () async {
    expect(
      () => storageUri('http://storage.invalid/a'),
      throwsA(isA<ChatError>()),
    );
    expect(
      () => storageUri('https://name@storage.invalid/a'),
      throwsA(isA<ChatError>()),
    );
    const path = '/conversations/1/uploads';
    const chunk = 320 * 1024;
    const size = chunk + 18;
    final chat = Dio(
      BaseOptions(
        baseUrl: 'https://chat.invalid/base/api/v1',
        headers: {'Authorization': 'chat'},
      ),
    );
    final storage = Dio();
    final ranges = <String>[];
    var completed = 0;
    chat.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.method, 'POST');
          expect(options.headers['Authorization'], 'chat');
          final finish = options.path.endsWith('/complete');
          if (finish) {
            completed++;
            expect(options.path, '$path/task/complete');
            expect(options.data, isNull);
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': finish
                    ? <String, dynamic>{'state': 'ready', 'fileId': '9'}
                    : <String, dynamic>{
                        'state': 'uploading',
                        'method': 'PUT',
                        'transferMode': 'direct',
                        'offset': '8',
                        'chunkSize': '$chunk',
                        'uploadUrl': 'https://storage.invalid/task',
                        'completeUrl': '/api/v1$path/task/complete',
                      },
              },
            ),
          );
        },
      ),
    );
    storage.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          expect(options.uri.host, 'storage.invalid');
          expect(options.headers.containsKey('Authorization'), isFalse);
          expect(options.headers.containsKey('Cookie'), isFalse);
          expect(options.method, 'PUT');
          ranges.add(options.headers['Content-Range']);
          final bytes = await (options.data as Stream<Uint8List>)
              .expand((x) => x)
              .toList();
          expect(bytes.length, options.headers['Content-Length']);
          final first = ranges.length == 1;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: first ? 202 : 201,
              data: <String, dynamic>{
                if (first) 'nextExpectedRanges': ['${chunk + 8}-'],
              },
            ),
          );
        },
      ),
    );
    final result = await ChunkUpload(chat, storage, CancelToken(), null).run(
      path,
      {'clientUploadId': 'task'},
      size,
      (a, b) => Stream.value(Uint8List(b - a)),
    );
    expect(ranges, [
      'bytes 8-${chunk + 7}/$size',
      'bytes ${chunk + 8}-${size - 1}/$size',
    ]);
    expect(result['fileId'], '9');
    expect(completed, 1);
  });

  test('proxy offset mismatch reuses request, skips confirmed payload and retries pending completion', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = FileApi(Uri.parse('http://127.0.0.1:${server.port}'), () => {});
    final dir = await Directory.systemTemp.createTemp('tr-retry-');
    addTearDown(() async {
      api.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final file = await File('${dir.path}/content').writeAsString('abc');
    const base = '/api/v1/conversations/1/uploads';
    var plans = 0, puts = 0, completes = 0;
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.uri.path == base) {
        final json = jsonDecode(await utf8.decoder.bind(request).join());
        expect(json['isAnimated'], true);
        expect(json['clientUploadId'], 'task');
        expect(json['sha256'], sha256.convert(utf8.encode('abc')).toString());
        response.write(
          jsonEncode({
            'data': {
              'state': 'uploading',
              'transferMode': 'proxy',
              'method': 'PUT',
              'chunkSize': '10',
              'offset': plans++ == 0 ? '1' : '3',
              'completeUrl': '$base/task/complete',
              'uploadUrl': '$base/task/content/token',
            },
          }),
        );
      } else if (request.method == 'PUT') {
        puts++;
        expect(await utf8.decoder.bind(request).join(), 'bc');
        response.statusCode = 409;
        response.write(jsonEncode({'code': 'UPLOAD_OFFSET_MISMATCH'}));
      } else {
        expect(request.uri.path, '$base/task/complete');
        if (completes++ == 0) {
          response.statusCode = 409;
          response.headers.set('Retry-After', '0');
          response.write(jsonEncode({'code': 'UPLOAD_PENDING'}));
        } else {
          response.write(
            jsonEncode({
              'data': {'state': 'ready', 'fileId': '9'},
            }),
          );
        }
      }
      await response.close();
    });
    final item = Outgoing(
      '1',
      'a',
      'c',
      '',
      DateTime.now(),
      file: PendingFile(
        file.path,
        'a.webp',
        3,
        'task',
        mime: 'image/webp',
        isAnimated: true,
      ),
    );
    final result = await api.upload(
      Outgoing.fromJson(jsonDecode(jsonEncode(item))),
      check: true,
      token: CancelToken(),
      progress: (_) {},
    );
    expect(result.fileId, '9');
    expect([plans, puts, completes], [2, 1, 2]);
  });

  test('download resumes a partial file, rejects a mismatched range and replaces on 200', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = FileApi(Uri.parse('http://127.0.0.1:${server.port}'), () => {});
    final dir = await Directory.systemTemp.createTemp('tr-range-');
    addTearDown(() async {
      api.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final target = File('${dir.path}/case.part');
    var count = 0;
    server.listen((request) async {
      expect(request.headers.value('range'), 'bytes=2-');
      final response = request.response;
      if (count < 2) {
        response.statusCode = 206;
        response.headers.set(
          'content-range',
          count == 0 ? 'bytes 2-4/5' : 'bytes 1-4/5',
        );
        response.write('llo');
      } else {
        response.write('hello');
      }
      count++;
      await response.close();
    });
    Future<void> run() async {
      await target.writeAsString('he');
      final hash = await api.download(
        Attachment(
          '1',
          'a',
          5,
          'text/plain',
          sha256: sha256.convert(utf8.encode('hello')).toString(),
        ),
        target,
        CancelToken(),
        (_) {},
      );
      expect(await target.readAsString(), 'hello');
      expect(hash, sha256.convert(utf8.encode('hello')).toString());
    }

    await run();
    await expectLater(run(), throwsA(isA<ChatError>()));
    await run();
  });
}
