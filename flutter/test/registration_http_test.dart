import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/registration.dart';

void main() {
  test(
    'native builds declare a valid device type, independent of window size',
    () {
      expect(ChatApi.nativeDeviceType(mobileOS: false, variant: ''), 'desktop');
      expect(ChatApi.nativeDeviceType(mobileOS: true, variant: ''), 'mobile');
      expect(
        ChatApi.nativeDeviceType(mobileOS: true, variant: 'mobile'),
        'mobile',
      );
      expect(
        ChatApi.nativeDeviceType(mobileOS: true, variant: 'tablet'),
        'tablet',
      );
      expect(
        () => ChatApi.nativeDeviceType(mobileOS: true, variant: 'web'),
        throwsA(isA<ChatError>()),
      );
    },
  );
  test(
    'oversized UTF-8 login fields are explained before any request',
    () async {
      final api = ChatApi(Uri.parse('https://example.invalid'));
      addTearDown(api.close);
      await expectLater(
        api.login('林' * 43, 'test'),
        throwsA(
          isA<ChatError>().having((e) => e.message, 'account', contains('128')),
        ),
      );
      await expectLater(
        api.login('test', '密' * 342),
        throwsA(
          isA<ChatError>().having(
            (e) => e.message,
            'password',
            contains('1024'),
          ),
        ),
      );
    },
  );
  test('registration uses the public endpoints before device login', () async {
    final mock = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = ChatApi(parseServer('http://127.0.0.1:${mock.port}/chat/'));
    addTearDown(() async {
      api.close();
      await mock.close(force: true);
    });
    final calls = <String>[];
    final payloads = <Map<String, dynamic>>[];
    mock.listen((request) async {
      calls.add('${request.method} ${request.uri.path}');
      expect(request.headers.value('authorization'), isNull);
      if (request.method == 'POST') {
        expect(request.headers.contentType?.mimeType, 'application/json');
        payloads.add(jsonDecode(await utf8.decoder.bind(request).join()));
      }
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (calls.length == 2) {
        response.statusCode = 503;
        response.headers.set('Retry-After', '4');
        response.write(
          jsonEncode({
            'code': 'SERVICE_BUSY',
            'message': '繁忙',
            'requestId': 'example',
          }),
        );
      } else {
        response.write(
          jsonEncode({
            'data': switch (calls.length) {
              1 => {'mode': 'invite'},
              3 => {'userId': '42', 'displayName': '小林'},
              _ => {
                'userId': '42',
                'displayName': '小林',
                'token': 'test-device',
              },
            },
            'requestId': 'example',
          }),
        );
      }
      await response.close();
    });
    final mode = await api.registrationMode();
    final form = Registration(
      account: ' Alice ',
      password: ' abcdefg ',
      displayName: ' 小林 ',
      inviteCode: ' CODE ',
    );
    await expectLater(
      api.register(form, mode),
      throwsA(
        isA<ChatError>()
            .having((e) => e.code, 'code', 'SERVICE_BUSY')
            .having(
              (e) => e.retryAfter,
              'retryAfter',
              const Duration(seconds: 4),
            ),
      ),
    );
    await api.register(form, mode);
    final session = await api.login(form.account, form.password);
    expect(session.user.id, '42');
    expect(calls, [
      'GET /chat/api/v1/registration',
      'POST /chat/api/v1/register',
      'POST /chat/api/v1/register',
      'POST /chat/api/v1/session',
    ]);
    expect(payloads[1], {
      'account': 'Alice',
      'password': ' abcdefg ',
      'displayName': '小林',
      'inviteCode': 'CODE',
    });
    expect(
      payloads.last.keys,
      unorderedEquals(['account', 'password', 'deviceName', 'deviceType']),
    );
    expect(payloads.last['deviceType'], 'desktop');
    expect(payloads.last['deviceName'], isNotEmpty);
    expect(payloads.last['account'], 'Alice');
    expect(payloads.last['password'], ' abcdefg ');
  });
}
