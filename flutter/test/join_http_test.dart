import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

void main() {
  test(
    'private chat and group invites resolve numeric IDs via the user path',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = ChatApi(Uri.parse('http://127.0.0.1:${server.port}'), 'test');
      addTearDown(() async {
        api.close();
        await server.close(force: true);
      });
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(request.uri.toString(), '/api/v1/users/9007199254740993');
        expect(request.headers.value('authorization'), 'Bearer test');
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'data': {
              'userId': '9007199254740993',
              'displayName': '小陈',
              'online': true,
            },
          }),
        );
        await request.response.close();
      });
      final user = await api.lookup('9007199254740993');
      expect(user.id, '9007199254740993');
      expect(user.name, '小陈');
      expect(user.online, isTrue);
    },
  );

  test('group lookup, apply, paging, review and policy match v9', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = ChatApi(Uri.parse('http://127.0.0.1:${server.port}'), 'test');
    addTearDown(() async {
      api.close();
      await server.close(force: true);
    });
    final calls = <String>[];
    final writes = <Json>[];
    const pending = {
      'groupId': '7',
      'title': '读书会',
      'joinRequestId': '42',
      'applicantId': '9',
      'applicantName': '阿杰',
      'state': 'pending',
      'message': '申请加入',
    };
    final room = summary(id: '7', membership: 'm7');
    server.listen((request) async {
      final path = request.uri.path;
      calls.add('${request.method} $path');
      expect(request.headers.value('authorization'), 'Bearer test');
      if (request.method != 'GET') {
        writes.add(jsonDecode(await utf8.decoder.bind(request).join()));
      }
      final cursor = request.uri.queryParameters['cursor'];
      final response = request.response;
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'data': switch (path) {
            '/api/v1/groups/7' => {
              'groupId': '7',
              'title': '读书会',
              'joinPolicy': 'approval',
              'joined': false,
            },
            '/api/v1/groups/7/join' => pending,
            '/api/v1/join-requests' =>
              cursor == null
                  ? {
                      'items': [pending],
                      'hasMore': true,
                      'nextCursor': 'p2',
                    }
                  : {
                      'items': [
                        {
                          ...pending,
                          'joinRequestId': '41',
                          'state': 'rejected',
                          'remark': '已满',
                        },
                      ],
                      'hasMore': false,
                    },
            '/api/v1/conversations/7/join-requests' => {
              'items': [pending],
              'hasMore': false,
            },
            _ => room,
          },
        }),
      );
      await response.close();
    });
    final id = ChatApi.newId();
    final info = await api.findGroup('7');
    expect(info.open || info.joined || info.pending, isFalse);
    final result = await api.joinGroup(info.id, id, '申请加入');
    expect(result.state, 'pending');
    final records = await api.joinRequests(null);
    expect(records.map((r) => r.id), ['42', '41']);
    expect(records.last.remark, '已满');
    final item = (await api.joinRequests('7')).single;
    expect(item.applicant.name, '阿杰');
    final group = Conversation.fromJson(room);
    await api.edit(group, 'PUT', '/join-requests/${item.id}', {
      'decision': 'approve',
      'remark': '欢迎',
    });
    await api.edit(group, 'PUT', '/join-policy', {'joinPolicy': 'open'});
    await api.create(requestId: ChatApi.newId(), title: '读书会', openJoin: true);
    expect(calls, [
      'GET /api/v1/groups/7',
      'POST /api/v1/groups/7/join',
      'GET /api/v1/join-requests',
      'GET /api/v1/join-requests',
      'GET /api/v1/conversations/7/join-requests',
      'PUT /api/v1/conversations/7/join-requests/42',
      'PUT /api/v1/conversations/7/join-policy',
      'POST /api/v1/conversations',
    ]);
    expect(writes[0], {'clientRequestId': id, 'message': '申请加入'});
    expect(writes[1], {
      'membershipId': 'm7',
      'decision': 'approve',
      'remark': '欢迎',
    });
    expect(writes[2], {'membershipId': 'm7', 'joinPolicy': 'open'});
    expect(writes.last['joinPolicy'], 'open');
  });
}
