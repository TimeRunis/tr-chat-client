import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/live_connection.dart';

void main() {
  test(
    'a dropped socket retries and repeated starts share one handshake',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = ChatApi(Uri.parse('http://127.0.0.1:${server.port}'));
      final first = Completer<void>();
      final second = Completer<void>();
      final sockets = <WebSocket>[];
      var refreshes = 0;
      final connection = LiveConnection(
        api,
        (event, data) {
          if (event == 'session.ready') {
            (first.isCompleted ? second : first).complete();
          }
        },
        () {},
        () => refreshes++,
      );
      addTearDown(() async {
        connection.pause();
        api.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      });
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        unawaited(socket.drain<void>());
        socket.add('{"type":"session.ready","version":1,"data":{}}');
      });
      unawaited(connection.start());
      unawaited(connection.start());
      await first.future.timeout(const Duration(seconds: 5));
      expect(connection.state, ConnectionState.online);
      await connection.start();
      await sockets.single.close();
      await second.future.timeout(const Duration(seconds: 6));
      expect(sockets, hasLength(2));
      expect(refreshes, 1);
      expect(connection.state, ConnectionState.online);
      connection.pause();
      expect(connection.state, ConnectionState.paused);
    },
  );
}
