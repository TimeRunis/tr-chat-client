import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/local_files.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';

import 'support/fixtures.dart';

void main() {
  late HttpServer server;
  late ChatApi api;
  late ChatController chat;
  late Timeline t;
  late Directory temp;
  final calls = <String>[];
  const attachment = Attachment('42', '海边.mp4', 5, 'video/mp4');
  const pending = {
    'invitationId': '36',
    'kind': 'direct',
    'inviteeId': '44',
    'conversationId': '21',
    'state': 'pending',
  };
  setUp(() async {
    calls.clear();
    temp = await Directory.systemTemp.createTemp('tr-test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = ChatApi(
      parseServer('http://127.0.0.1:${server.port}/chat/'),
      'test-device',
    );
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'device'));
    t = repo.put(Conversation.fromJson(summary(latest: 0)))..merge([]);
    chat = ChatController(repo, () {});
  });
  tearDown(() async {
    chat.dispose();
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  void mock(Future<Json?> Function(HttpRequest request) handle) {
    server.listen((r) async {
      calls.add('${r.method} ${r.uri.path.replaceFirst('/chat/api/v1', '')}');
      expect(r.uri.path, startsWith('/chat/api/v1/'));
      expect(r.headers.value('authorization'), 'Bearer test-device');
      expect(r.uri.toString(), isNot(contains('test-device')));
      final data = await handle(r);
      if (data != null) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(
          jsonEncode(r.response.statusCode >= 400 ? data : {'data': data}),
        );
      }
      await r.response.close();
    });
  }

  Future<Json> read(HttpRequest r) async =>
      jsonDecode(await utf8.decoder.bind(r).join());
  Future<PendingFile> pick() async {
    final file = await File('${temp.path}/file.mp4').writeAsString('hello');
    return PendingFile(file.path, attachment.name, 5, ChatApi.newId());
  }

  test(
    'attachment forward sends only source ID, target membership and retry ID',
    () async {
      final source = Message(
        'm',
        '2',
        '4',
        'source',
        '',
        DateTime.now(),
        9,
        file: attachment,
      );
      final item = Outgoing(
        t.room.id,
        t.room.membership,
        ChatApi.newId(),
        '',
        DateTime.now(),
        forward: PendingForward(source, 'source-membership'),
      );
      mock((r) async {
        expect(await read(r), {
          'clientMessageId': item.clientId,
          'membershipId': t.room.membership,
          'sourceFileId': attachment.id,
        });
        return {
          'conversationId': t.room.id,
          'messageId': '101',
          'seq': '1',
          'type': 'file',
          'senderId': me.id,
          'clientMessageId': item.clientId,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'file': {...attachment.toJson(), 'fileId': '43'},
        };
      });
      final restored = Outgoing.fromJson(jsonDecode(jsonEncode(item)));
      expect(restored.forward!.membership, 'source-membership');
      expect(restored.forward!.messageId, source.id);
      expect(restored.forward!.file.name, attachment.name);
      expect((await api.send(restored)).file!.id, '43');
      expect(calls, ['POST /conversations/1/messages/forward']);
    },
  );

  test('HTTP requests use exclusive bounds and the exact gap length', () async {
    final queries = <Map<String, String>>[];
    mock((r) async {
      queries.add(r.uri.queryParameters);
      return {'items': [], 'hasMore': false};
    });
    await api.history('1', before: 11, limit: 2);
    await api.history('1', after: 12, limit: 1);
    expect(queries, [
      {'beforeSeq': '11', 'limit': '2'},
      {'afterSeq': '12', 'limit': '1'},
    ]);
  });

  test('pending direct never creates an accessible room', () async {
    mock((r) async {
      if (r.method == 'GET') return {'items': []};
      expect(await read(r), {
        'clientRequestId': 'request',
        'kind': 'direct',
        'peerId': '44',
      });
      return pending;
    });
    final result = await chat.create(requestId: 'request', peer: '44');
    expect(result?.state, 'pending');
    expect(chat.repo.rooms.keys, ['1']);
    expect(chat.active, isNull);
    expect(chat.sentInvitations['36'], '44');
    await chat.refreshInbox();
  });
  test('stream URL preserves proxy prefix, credentials stay in headers', () {
    final source = api.playback(attachment);
    expect(
      source.uri.toString(),
      'http://127.0.0.1:${server.port}/chat/api/v1/files/42/content',
    );
    expect(source.headers, {'Authorization': 'Bearer test-device'});
  });
  test(
    'group history and category cursors follow current membership',
    () async {
      const policy = (mode: 'last', count: 12);
      mock((r) async {
        if (r.method == 'PUT') {
          expect(r.uri.path, endsWith('/1/history-policy'));
          expect(await read(r), {
            'membershipId': 'a',
            'historyPolicy': {'mode': 'last', 'count': 12},
          });
          return {...summary(), 'historyPolicy': policy.toJson()};
        }
        if (r.method == 'POST') {
          final body = await read(r);
          expect(body['historyPolicy'], policy.toJson());
          return {...summary(), 'historyPolicy': policy.toJson()};
        }
        expect(r.uri.path, endsWith('/1/files'));
        expect(r.uri.queryParameters['category'], 'video');
        final first = r.uri.queryParameters['cursor'] == null;
        if (!first) expect(r.uri.queryParameters['cursor'], 'opaque+/=');
        return {
          'items': [
            if (first)
              {
                'conversationId': '1',
                'messageId': '34',
                'seq': '2',
                'senderName': '林夏',
                'createdAt': DateTime.now().toIso8601String(),
                'file': attachment.toJson(),
              },
          ],
          'hasMore': first,
          'nextCursor': first ? 'opaque+/=' : null,
        };
      });
      final group = await api.create(
        requestId: 'request',
        title: '设计小组',
        historyPolicy: policy,
      ) as Conversation;
      expect(group.historyPolicy, policy);
      await api.edit(t.room, 'PUT', '/history-policy', {
        'historyPolicy': policy.toJson(),
      });
      final first = await chat.groupFiles(t, FileCategory.video, null);
      expect(first.items.single.file.id, '42');
      expect(first.items.single.senderName, '林夏');
      final last = await chat.groupFiles(t, FileCategory.video, first.next);
      expect(last.next, isNull);
      await chat.repo.forget('1', 'a');
      await expectLater(
        chat.groupFiles(t, FileCategory.video, null),
        throwsA(isA<ChatError>()),
      );
      expect(calls.length, 4);
    },
  );
  test('immediate cancel does not start the upload', () async {
    final task = chat.sendFile(t, await pick());
    chat.uploads.cancel(t.pending.single);
    await task;
    expect(t.pending.single.state, Delivery.failed);
    expect(t.pending.single.error, '上传已取消');
    expect(calls, isEmpty);
  });
  test('invitation pagination, decisions, group invite and leave use the documented fields', () async {
    final bodies = <Json>[];
    mock((r) async {
      if (r.method == 'GET') {
        final next = r.uri.queryParameters['cursor'] == 'next';
        return {
          'items': [
            if (next)
              {
                ...pending,
                'kind': 'group',
                'title': '读书会',
                'invitationId': '37',
              }
            else
              pending,
          ],
          'hasMore': !next,
          'nextCursor': next ? '' : 'next',
        };
      }
      bodies.add(await read(r));
      if (r.method == 'PUT') {
        return {
          ...pending,
          'state': bodies.last['decision'] == 'accept'
              ? 'accepted'
              : 'declined',
        };
      }
      return {};
    });
    final list = await api.invitations();
    expect(list.map((i) => i.id), ['36', '37']);
    expect(list.last.title, '读书会');
    expect((await api.decide('36', true)).state, 'accepted');
    expect((await api.decide('37', false)).state, 'declined');
    await api.edit(t.room, 'POST', '/invitations', {'userId': '2'});
    await api.edit(t.room, 'POST', '/leave');
    expect(calls, [
      'GET /invitations',
      'GET /invitations',
      'PUT /invitations/36',
      'PUT /invitations/37',
      'POST /conversations/1/invitations',
      'POST /conversations/1/leave',
    ]);
    expect(bodies, [
      {'decision': 'accept'},
      {'decision': 'decline'},
      {'membershipId': 'a', 'userId': '2'},
      {'membershipId': 'a'},
    ]);
  });

  for (final legacy in [false, true]) {
    test(
      'PSD upload uses a generic file type and stable message ID (legacy: $legacy)',
      () async {
        const name = '稿件.PSD';
        const doc = Attachment('43', name, 5, 'application/octet-stream');
        final source = await File('${temp.path}/$name').writeAsString('8BPS!');
        final picked = legacy
            ? PendingFile(
                source.path,
                name,
                5,
                'old',
                attempted: true,
                mime: 'image/vnd.adobe.photoshop',
              )
            : PendingFile(source.path, name, 5, ChatApi.newId());
        final id = picked.uploadId;
        final item = Outgoing(
          '1',
          'a',
          'stable',
          '',
          DateTime.now(),
          file: picked,
        );
        chat.repo.outbox.items[item.clientId] = item;
        t.pending.add(item);
        mock((r) async {
          if (r.uri.path.endsWith('/uploads')) {
            final body = await read(r);
            expect(body['clientUploadId'], legacy ? isNot(id) : id);
            expect(body['mediaType'], 'application/octet-stream');
            expect(body['isAnimated'], false);
            expect(body['name'], name);
            return {
              'state': 'uploading',
              'method': 'PUT',
              'transferMode': 'proxy',
              'chunkSize': '5',
              'offset': '0',
              'uploadUrl':
                  '/api/v1/conversations/1/uploads/${picked.uploadId}/content/task',
            };
          }
          if (r.method == 'PUT') {
            expect(await utf8.decoder.bind(r).join(), '8BPS!');
            return {...doc.toJson(), 'state': 'ready'};
          }
          final message = await read(r);
          expect(message['clientMessageId'], 'stable');
          expect(message['fileId'], '43');
          return {
            'messageId': '11',
            'conversationId': '1',
            'senderId': me.id,
            'clientMessageId': 'stable',
            'seq': '1',
            'createdAt': DateTime.now().toIso8601String(),
            'type': 'file',
            'file': doc.toJson(),
          };
        });
        await chat.deliver(t, item);
        expect(t.pending, isEmpty);
        expect(t.messages.single.preview, '[文件] 稿件.PSD');
        expect(await source.readAsString(), '8BPS!');
      },
    );
  }

  test('proxy upload, 202 offset, file binding, thumbnail and authenticated download', () async {
    final picked = await pick();
    String? client;
    mock((r) async {
      if (r.uri.path.endsWith('/uploads')) {
        expect(await read(r), {
          'membershipId': 'a',
          'name': picked.name,
          'mediaType': 'video/mp4',
          'size': '5',
          'clientUploadId': picked.uploadId,
          'isAnimated': false,
          'sha256': '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824',
        });
        client = t.pending.single.clientId;
        return {
          'state': 'uploading',
          'method': 'PUT',
          'transferMode': 'proxy',
          'chunkSize': '3',
          'offset': '0',
          'uploadUrl':
              '/api/v1/conversations/1/uploads/${picked.uploadId}/content/task',
        };
      }
      if (r.method == 'PUT') {
        final body = await utf8.decoder.bind(r).join();
        if (body == 'hel') {
          expect(r.headers.contentLength, 3);
          expect(r.headers.value('Content-Range'), 'bytes 0-2/5');
          r.response.statusCode = 202;
          return {'offset': '3'};
        }
        expect(body, 'lo');
        expect(r.headers.value('Content-Range'), 'bytes 3-4/5');
        return {...attachment.toJson(), 'state': 'ready'};
      }
      if (r.uri.path.endsWith('/messages')) {
        expect(await read(r), {
          'membershipId': 'a',
          'clientMessageId': client,
          'fileId': '42',
          'type': 'file',
        });
        return {
          'messageId': '11',
          'conversationId': '1',
          'senderId': me.id,
          'clientMessageId': client,
          'seq': '1',
          'createdAt': DateTime.now().toIso8601String(),
          'text': null,
          'type': 'file',
          'file': attachment.toJson(),
        };
      }
      r.response.add(
        utf8.encode(r.uri.path.endsWith('thumbnail') ? 'thumb' : 'hello'),
      );
      return null;
    });
    t.draft = '保留草稿';
    await chat.sendFile(t, picked);
    expect(t.pending, isEmpty);
    expect(t.draft, '保留草稿');
    expect(t.messages.single.preview, '[视频]');
    expect(chat.repo.outbox.items, isEmpty);
    expect(
      await chat.thumbnail(t, attachment, CancelToken()),
      utf8.encode('thumb'),
    );
    final target = File('${temp.path}/test.mp4');
    await chat.download(t, attachment, target, CancelToken(), (_) {});
    expect(await target.readAsString(), 'hello');
    expect(calls, [
      'POST /conversations/1/uploads',
      'PUT /conversations/1/uploads/${picked.uploadId}/content/task',
      'PUT /conversations/1/uploads/${picked.uploadId}/content/task',
      'POST /conversations/1/messages',
      'GET /files/42/thumbnail',
      'GET /files/42/content',
    ]);
  });
  test(
    'a restored upload checks the original id before resending a bound message',
    () async {
      final picked = await pick();
      final outgoing = Outgoing(
        '1',
        'a',
        'original',
        '',
        DateTime.now(),
        file: picked,
      );
      final restored = Outgoing.fromJson(jsonDecode(jsonEncode(outgoing)));
      chat.repo.outbox.items[restored.clientId] = restored;
      t.pending.add(restored);
      mock((r) async {
        if (r.uri.path.endsWith('/uploads')) {
          expect((await read(r))['clientUploadId'], picked.uploadId);
          return {'fileId': '42', 'state': 'bound'};
        }
        expect((await read(r))['clientMessageId'], 'original');
        return {
          'messageId': '11',
          'conversationId': '1',
          'senderId': me.id,
          'clientMessageId': 'original',
          'seq': '1',
          'createdAt': DateTime.now().toIso8601String(),
          'file': attachment.toJson(),
        };
      });
      await chat.deliver(t, restored);
      expect(t.pending, isEmpty);
      expect(calls, [
        'POST /conversations/1/uploads',
        'POST /conversations/1/messages',
      ]);
    },
  );
  test('a missing upload does not cross a membership change', () async {
    final picked = (await pick())..attempted = true;
    mock((r) async {
      if (r.uri.path.endsWith('/conversations')) {
        return {
          'items': [summary(membership: 'new')],
        };
      }
      r.response.statusCode = 404;
      return {'code': 'NOT_FOUND'};
    });
    await chat.sendFile(t, picked);
    expect(t.pending.single.state, Delivery.failed);
    expect(calls, ['POST /conversations/1/uploads', 'GET /conversations']);
  });
  test('quota, unavailable thumbnail and unsafe download filenames', () async {
    mock((r) async {
      await r.drain<void>();
      r.response.statusCode = r.method == 'GET' ? 404 : 413;
      return {'code': r.method == 'GET' ? 'NOT_FOUND' : 'FILE_QUOTA'};
    });
    await chat.sendFile(t, await pick());
    expect(t.pending.single.error, '附件存储空间不足');
    await expectLater(
      chat.thumbnail(t, attachment, CancelToken()),
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 404)),
    );
    expect(LocalFiles.safeName('../folder/hello.png'), '.._folder_hello.png');
    expect(LocalFiles.safeName('nul.txt'), '_nul.txt');
    expect(LocalFiles.safeName('..'), 'file');
  });
  test(
    'a multi-chunk upload keeps its digest on retry and rejects changed bytes',
    () async {
      final bytes = List<int>.generate(150000, (index) => index % 256);
      final source = await File('${temp.path}/content').writeAsBytes(bytes);
      final file = PendingFile(
        source.path,
        'data.bin',
        bytes.length,
        ChatApi.newId(),
      );
      final item = Outgoing(
        '1',
        'a',
        'message',
        '',
        DateTime.now(),
        file: file,
      );
      final bodies = <Json>[];
      mock((request) async {
        bodies.add(await read(request));
        return {'state': 'ready', 'fileId': '42'};
      });
      Future<void> submit(CancelToken token) async {
        await api.files.upload(
          item,
          check: bodies.isNotEmpty,
          token: token,
          progress: (_) {},
        );
      }

      await expectLater(
        submit(CancelToken()..cancel()),
        throwsA(isA<ChatError>().having((e) => e.status, 'status', 499)),
      );
      expect(calls, isEmpty);
      await submit(CancelToken());
      await submit(CancelToken());
      expect(bodies.first['sha256'], sha256.convert(bytes).toString());
      expect(bodies.last, bodies.first);
      final modified = await source.lastModified();
      await source.writeAsBytes(bytes.reversed.toList());
      await source.setLastModified(
        modified.subtract(const Duration(minutes: 1)),
      );
      await expectLater(
        submit(CancelToken()),
        throwsA(isA<ChatError>().having((e) => e.status, 'status', 400)),
      );
      expect(bodies, hasLength(2));
    },
  );

  test('cancelling while polling prevents binding', () async {
    final started = Completer<void>();
    mock((r) async {
      await r.drain<void>();
      started.complete();
      r.response.statusCode = 202;
      return {'state': 'uploading'};
    });
    final task = chat.sendFile(t, await pick());
    await started.future;
    chat.uploads.cancel(t.pending.single);
    await task;
    expect(t.pending.single.state, Delivery.failed);
    expect(calls, ['POST /conversations/1/uploads']);
  });
}
