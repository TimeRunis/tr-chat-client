import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/image_upload.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

void main() {
  test(
    'group photo uses member multipart, versioned download and query deletion',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final root = await Directory.systemTemp.createTemp('tr-group-avatar-');
      final api = ChatApi(
        parseServer('http://127.0.0.1:${server.port}/chat/'),
        'test-token',
      );
      final cache = AttachmentCache(root, api.files);
      final outbox = Outbox(MemoryStore(), 'test');
      final repo = ChatRepository(api, me, outbox, cache: cache);
      final chat = ChatController(repo, () {});
      addTearDown(() async {
        chat.dispose();
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final data = summary(
        role: 'admin',
        membership: 'my-membership',
        unread: 1,
      );
      final t = repo.put(Conversation.fromJson(data));
      const url = '/api/v1/conversations/1/avatar?v=43';
      final source = File(
        'tool/media/flutter_assets/preview/gecko-320-213.jpg',
      );
      final bytes = await compressedWebP(source, avatar: true);
      final calls = <String>[];
      final forms = <String>[];
      final auth = <String?>[];
      server.listen((req) async {
        final response = req.response;
        calls.add('${req.method} ${req.uri}');
        auth.add(req.headers.value('authorization'));
        if (req.method == 'GET') {
          response.headers.contentType = ContentType('image', 'jpeg');
          response.add(await source.readAsBytes());
        } else {
          if (req.method == 'PUT') {
            final boundary = req.headers.contentType!.parameters['boundary']!;
            final body = latin1.decode(
              await req.expand((chunk) => chunk).toList(),
            );
            forms.addAll(
              body
                  .split('--$boundary')
                  .where((part) => part.contains('content-disposition:')),
            );
          }
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'data': {...data, if (req.method == 'PUT') 'avatarUrl': url},
            }),
          );
        }
        await response.close();
      });
      await chat.changeGroupAvatar(t, bytes);
      expect(t.room.avatarUrl, url);
      expect(t.room.unread, 1);
      expect(t.messages, isEmpty);
      expect(forms, hasLength(2));
      expect(
        forms.first,
        contains('name="membershipId"\r\n\r\nmy-membership\r\n'),
      );
      expect(forms.last, contains('name="file"; filename="avatar.webp"'));
      expect(forms.last, contains('image/webp'));
      expect(forms.last, endsWith('${latin1.decode(bytes)}\r\n'));
      final photo = await chat.avatar(url);
      expect(photo, await source.readAsBytes());
      final local = AttachmentCache.forCleanup(root);
      try {
        final restored = ChatRepository(api, me, outbox, cache: local)
          ..restore();
        expect(restored.rooms['1']!.room.avatarUrl, url);
        expect(await local.avatar(url), photo);
        expect(
          (await restored.localFiles(
            restored.rooms['1']!,
            FileCategory.all,
            null,
          )).items,
          isEmpty,
        );
      } finally {
        await local.close();
      }
      await chat.changeGroupAvatar(t, null);
      expect(t.room.avatarUrl, isNull);
      expect(t.room.unread, 1);
      expect(
        cache.workspace.headers().single.containsKey('avatarUrl'),
        isFalse,
      );
      expect((await cache.usage())[CacheKind.image], photo.length);
      expect(auth, everyElement('Bearer test-token'));
      expect(calls, [
        'PUT /chat/api/v1/conversations/1/avatar',
        'GET /chat/api/v1/conversations/1/avatar?v=43',
        'DELETE /chat/api/v1/conversations/1/avatar?membershipId=my-membership',
      ]);
    },
  );

  test('progress alone updates a changed or removed group photo and members cannot edit', () async {
    final api = PreviewApi()..populate();
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'test'));
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    await repo.refresh();
    final t = repo.rooms['1']!;
    const url = '/api/v1/conversations/1/avatar?v=5';
    api.rows.first['avatarUrl'] = url;
    await repo.refresh();
    expect(t.room.avatarUrl, url);
    api.rows.first.remove('avatarUrl');
    await repo.refresh();
    expect(t.room.avatarUrl, isNull);
    api.rows.first['role'] = 'member';
    await repo.refresh();
    await expectLater(
      chat.changeGroupAvatar(t, null),
      throwsA(isA<ChatError>().having((e) => e.status, 'status', 403)),
    );
    await expectLater(
      chat.changeGroupAvatar(repo.rooms['2']!, null),
      throwsA(isA<ChatError>()),
    );
    final alreadyLeft = repo.rooms['3']!;
    await repo.forget('3', alreadyLeft.room.membership);
    await expectLater(
      chat.changeGroupAvatar(alreadyLeft, null),
      throwsA(isA<ChatError>()),
    );
  });
  test('avatar uses authenticated same-origin versioned URL, multipart PUT, DELETE and disk cache', () async {
    final root = await Directory.systemTemp.createTemp('tr-avatar-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = ChatApi(
      parseServer('http://127.0.0.1:${server.port}/chat/'),
      'test-token',
    );
    final cache = AttachmentCache(root, api.files);
    final repo = ChatRepository(
      api,
      me,
      Outbox(MemoryStore(), 'test'),
      cache: cache,
    );
    final chat = ChatController(repo, () {});
    addTearDown(() async {
      chat.dispose();
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    const url = '/api/v1/users/1/avatar?v=42';
    final src = File('tool/media/flutter_assets/preview/elephant-660-480.jpg');
    final bytes = await compressedWebP(src, avatar: true);
    expect(img.decodeWebP(bytes)!.numFrames, 1);
    final calls = <String>[];
    bool fail = false;
    server.listen((request) async {
      final response = request.response;
      calls.add('${request.method} ${request.uri}');
      expect(request.headers.value('authorization'), 'Bearer test-token');
      if (request.method == 'GET') {
        response.headers.contentType = ContentType('image', 'jpeg');
        response.add(await src.readAsBytes());
      } else {
        if (request.method == 'PUT') {
          expect(request.headers.contentType?.mimeType, 'multipart/form-data');
          final boundary = request.headers.contentType!.parameters['boundary']!;
          final body = latin1.decode(await request.expand((c) => c).toList());
          final parts = body.split('--$boundary');
          expect(parts.length, 3);
          final part = parts[1];
          final headers = part.substring(0, part.indexOf('\r\n\r\n'));
          expect(headers, contains('name="file"'));
          expect(headers.toLowerCase(), contains('content-type: image/webp'));
          expect(
            part.substring(headers.length + 4),
            '${latin1.decode(bytes)}\r\n',
          );
        }
        response.headers.contentType = ContentType.json;
        if (fail) {
          response.statusCode = 413;
          response.write(jsonEncode({'code': 'FILE_QUOTA', 'message': 'full'}));
        } else {
          response.write(
            jsonEncode({
              'data': {
                ...me.toJson(),
                if (request.method == 'PUT') 'avatarUrl': url,
              },
            }),
          );
        }
      }
      await response.close();
    });
    await chat.changeAvatar(bytes);
    expect(chat.me.avatarUrl, url);
    expect(cache.workspace.profile(me.id)!.avatarUrl, url);
    final photos = await Future.wait([chat.avatar(url), chat.avatar(url)]);
    expect(photos.first, await src.readAsBytes());
    expect((await cache.usage())[CacheKind.image], await src.length());
    cache.localOnly = true;
    expect(await chat.avatar(url), photos.first);
    await expectLater(
      chat.avatar('/api/v1/users/1/avatar?v=43'),
      throwsA(isA<ChatError>()),
    );
    cache.localOnly = false;
    await expectLater(
      chat.avatar('https://example.com/api/v1/users/1/avatar?v=42'),
      throwsA(isA<ChatError>()),
    );
    fail = true;
    await expectLater(
      chat.changeAvatar(bytes),
      throwsA(isA<ChatError>().having((e) => e.code, 'code', 'FILE_QUOTA')),
    );
    expect(chat.me.avatarUrl, url);
    fail = false;
    await chat.changeAvatar(null);
    expect(chat.me.avatarUrl, isNull);
    expect(cache.workspace.profile(me.id)!.avatarUrl, isNull);
    expect(calls, [
      'PUT /chat/api/v1/users/me/avatar',
      'GET /chat/api/v1/users/1/avatar?v=42',
      'PUT /chat/api/v1/users/me/avatar',
      'DELETE /chat/api/v1/users/me/avatar',
    ]);
    expect((await cache.usage())[CacheKind.image], await src.length());
    await cache.clear({CacheKind.image});
    expect(await cache.usage(), isEmpty);
  });

  test('contacts, group members and invite photos preserve the version across offline restart', () async {
    final root = await Directory.systemTemp.createTemp('tr-avatar-profiles-');
    final api = PreviewApi();
    final outbox = Outbox(MemoryStore(), 'test');
    final cache = AttachmentCache(root, api.files);
    final repo = ChatRepository(api, me, outbox, cache: cache);
    const url = '/api/v1/users/2/avatar?v=110';
    const p = Person('2', '林夏', 'admin', url);
    final direct = Conversation.fromJson({
      ...summary(group: false),
      'peer': p.toJson(),
    });
    repo.put(direct);
    final t = repo.put(Conversation.fromJson(summary(id: '2')));
    api.roster[1] = p;
    await repo.roster(t);
    await cache.close();
    final next = AttachmentCache(root, api.files);
    addTearDown(() async {
      await next.close();
      await root.delete(recursive: true);
      api.close();
    });
    final restored = ChatRepository(api, me, outbox, cache: next)..restore();
    expect(restored.rooms['1']!.room.peer!.avatarUrl, url);
    expect(restored.rooms['2']!.members[1].avatarUrl, url);
    expect(
      Invitation.fromJson({
        'invitationId': '3',
        'conversationId': '2',
        'state': 'pending',
        'inviterAvatarUrl': url,
      }).inviterAvatarUrl,
      url,
    );
  });
}
