import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/playback_stream.dart';

void main() {
  test(
    'closing a preview cancels pending playback before the first byte',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final relay = await PlaybackStream.open(
        Uri.parse('http://127.0.0.1:${origin.port}/content'),
        {},
      );
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        relay.close();
        await origin.close(force: true);
      });
      final received = Completer<void>();
      origin.listen((_) => received.complete());
      final request = await client.getUrl(relay.uri);
      final result = expectLater(request.close(), throwsA(isA<IOException>()));
      await received.future;
      relay.close();
      await result;
      expect(relay.received, 0);
    },
  );

  test(
    'playback relays GET, HEAD and seeks and counts only received bytes',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final source = Uri.parse('http://127.0.0.1:${origin.port}/files/9');
      final relay = await PlaybackStream.open(source, {
        'Authorization': 'Bearer test',
      });
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        relay.close();
        await origin.close(force: true);
      });
      int hits = 0;
      origin.listen((request) async {
        hits++;
        expect(request.uri.path, '/files/9');
        expect(request.headers.value('authorization'), 'Bearer test');
        expect(request.headers.value('accept-encoding'), 'identity');
        final partial = request.headers.value('range') == 'bytes=2-4';
        final response = request.response;
        response.headers.set('accept-ranges', 'bytes');
        response.headers.set('content-type', 'video/mp4');
        if (partial) {
          response.statusCode = 206;
          response.headers.set('content-range', 'bytes 2-4/6');
        }
        response.contentLength = partial ? 3 : 6;
        if (request.method == 'GET') response.write(partial ? 'cde' : 'abcdef');
        await response.close();
      });
      expect(relay.uri.host, '127.0.0.1');
      final head = await (await client.headUrl(relay.uri)).close();
      expect(head.contentLength, 6);
      await head.drain<void>();
      expect(relay.received, 0);
      final get = await (await client.getUrl(relay.uri)).close();
      expect(await utf8.decoder.bind(get).join(), 'abcdef');
      expect(relay.received, 6);
      final seek = await client.getUrl(relay.uri);
      seek.headers.set('range', 'bytes=2-4');
      final partial = await seek.close();
      expect(partial.statusCode, 206);
      expect(partial.headers.value('content-range'), 'bytes 2-4/6');
      expect(partial.headers.contentType?.mimeType, 'video/mp4');
      expect(await utf8.decoder.bind(partial).join(), 'cde');
      expect(relay.received, 9);
      final missing = await (await client.getUrl(relay.uri.replace(path: '/')))
          .close();
      expect(missing.statusCode, 404);
      await missing.drain<void>();
      expect(hits, 3);
      relay.close();
    },
  );
}
