import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../domain/models.dart';
import 'chat_api.dart';

enum ConnectionState { connecting, online, retrying, paused }

class LiveConnection {
  LiveConnection(this.api, this.onEvent, this.onChange, this.refresh);
  final ChatApi api;
  final void Function(String, Json) onEvent;
  final void Function() onChange, refresh;
  ConnectionState state = ConnectionState.paused;
  WebSocket? _socket;
  Timer? _retry, _poll, _ready;
  int _generation = 0, _attempt = 0;

  void _change(ConnectionState next) {
    state = next;
    if (next == ConnectionState.paused) {
      _poll?.cancel();
    } else if (next == ConnectionState.online ||
        _poll?.isActive != true ||
        _attempt == 0) {
      _poll?.cancel();
      _poll = Timer.periodic(
        Duration(seconds: next == ConnectionState.online ? 60 : 12),
        (_) => refresh(),
      );
    }
    onChange();
  }

  Future<void> start() async {
    if (state == ConnectionState.connecting ||
        state == ConnectionState.online) {
      return;
    }
    final cycle = ++_generation;
    _retry?.cancel();
    _socket?.close();
    _change(ConnectionState.connecting);
    try {
      final socket = await api.connect();
      if (cycle != _generation) {
        await socket.close();
        return;
      }
      _socket = socket;
      _ready = Timer(const Duration(seconds: 12), () => _disconnected(cycle));
      await for (final raw in socket) {
        if (cycle != _generation) return;
        final event = jsonDecode(raw as String) as Json;
        if (event['version'] != 1) continue;
        if (event['type'] == 'session.ready') {
          _ready?.cancel();
          _attempt = 0;
          _change(ConnectionState.online);
        }
        onEvent(event['type'], event['data'] ?? <String, dynamic>{});
      }
    } on Exception {
      // The HTTP sync below also discovers expired or revoked sessions.
    } finally {
      _disconnected(cycle);
    }
  }

  void _disconnected(int cycle) {
    if (cycle != _generation) return;
    _reset();
    _change(ConnectionState.retrying);
    if (_attempt == 0) refresh();
    final delay =
        min(30000, 1000 << min(5, _attempt++)) + Random().nextInt(650);
    _retry = Timer(Duration(milliseconds: delay), start);
  }

  void _reset() {
    _generation++;
    _ready?.cancel();
    _retry?.cancel();
    _socket?.close();
    _socket = null;
  }

  void pause() {
    _reset();
    _change(ConnectionState.paused);
  }
}
