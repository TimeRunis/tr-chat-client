import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/sticker_store.dart';
import 'package:tr_chat/domain/models.dart';

final icon = File('android/app/src/main/res/mipmap-mdpi/ic_launcher.png');
Json item(String id) => {
  'stickerId': id,
  'size': '${icon.lengthSync()}',
  'mediaType': 'image/png',
  'isAnimated': false,
};

void main() {
  test(
    'send uses stickerId only and preserves the server flag in history',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = ChatApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        'token',
      );
      addTearDown(() async {
        api.close();
        await server.close(force: true);
      });
      final outgoing = Outgoing(
        '7',
        'member',
        ChatApi.newId(),
        '',
        DateTime.now(),
        stickerId: '123',
      );
      final requests = <Json>[];
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.path, '/api/v1/conversations/7/messages');
        requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': {
              'messageId': '19',
              'senderId': '2',
              'conversationId': '7',
              'clientMessageId': outgoing.clientId,
              'createdAt': '2026-12-18T05:00:00Z',
              'seq': '91',
              'type': 'file',
              'file': {
                'fileId': '444',
                'name': 'sticker.png',
                'mediaType': 'image/png',
                'size': '900',
                'isAnimated': false,
                'isSticker': true,
              },
            },
          }),
        );
        await request.response.close();
      });
      final result = await api.send(outgoing);
      expect(requests, [
        {
          'membershipId': 'member',
          'clientMessageId': outgoing.clientId,
          'type': 'sticker',
          'stickerId': '123',
        },
      ]);
      final cached = Message.fromJson(result.toJson());
      expect(cached.file!.isSticker, isTrue);
      expect(cached.file!.id, '444');
      expect(cached.preview, '[表情]');
      expect(
        Attachment.fromJson({...cached.file!.toJson(), 'isInvalid': true})
            .preview,
        '[附件已失效]',
      );
      expect(
        const Attachment(
          '1',
          'photo.gif',
          50,
          'image/gif',
          isAnimated: true,
        ).preview,
        '[图片]',
      );
    },
  );

  test(
    'sticker API paginates, reuses a local copy and batch deletes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = ChatApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        'token',
      );
      final root = await Directory.systemTemp.createTemp('tr_sticker_test');
      addTearDown(() async {
        api.close();
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final store = StickerStore('one', api, support: root);
      var downloads = 0;
      final payloads = <Json>[];
      server.listen((request) async {
        expect(request.headers.value('authorization'), 'Bearer token');
        final res = request.response;
        if (request.method == 'POST') {
          payloads.add(jsonDecode(await utf8.decoder.bind(request).join()));
        }
        if (request.uri.path == '/api/v1/stickers/7/content') {
          downloads++;
          res.headers.contentType = ContentType('image', 'png');
          res.add(icon.readAsBytesSync());
        } else {
          final first = request.uri.queryParameters['cursor'] == null;
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'data': switch ('${request.method} ${request.uri.path}') {
                'POST /api/v1/stickers' => item('7'),
                'GET /api/v1/stickers' => {
                  'items': [item(first ? '7' : '8')],
                  'hasMore': first,
                  if (first) 'nextCursor': 'page2',
                },
                'POST /api/v1/stickers/batch-delete' => {'removed': 2},
                _ => fail('unexpected request ${request.uri}'),
              },
            }),
          );
        }
        await res.close();
      });
      expect((await api.addSticker('123')).id, '7');
      final all = await store.list();
      expect(all.map((s) => s.id), ['7', '8']);
      final copy = await store.content(all.first);
      expect((await store.content(all.first)).path, copy.path);
      expect(await copy.readAsBytes(), await icon.readAsBytes());
      expect(downloads, 1);
      final other = StickerStore('two', api, support: root);
      final otherCopy = await other.content(all.first);
      expect(otherCopy.path, isNot(copy.path));
      await store.remove(all);
      expect(payloads, [
        {'sourceFileId': '123'},
        {
          'stickerIds': ['7', '8'],
        },
      ]);
      expect(await copy.exists(), isFalse);
      expect(await otherCopy.exists(), isTrue);
    },
  );
}
