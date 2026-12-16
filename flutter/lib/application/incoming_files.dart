import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/local_files.dart';

/// The native side buffers cold starts until the Flutter handler is ready.
/// A batch stays together until the user chooses a destination or cancels.
class IncomingFiles extends ChangeNotifier {
  static const channel = OptionalMethodChannel('tr_chat/incoming');
  final _pending = Queue<List<String>>();
  bool _closed = false;
  bool get hasFiles => _pending.isNotEmpty;
  List<String> take() => _pending.removeFirst();

  Future<void> connect() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'files') add((call.arguments as List).cast<String>());
    });
    final initial = await channel.invokeListMethod<List>('ready');
    for (final batch in initial ?? const <List>[]) {
      add(batch.cast<String>());
    }
  }

  void add(List<String> paths) {
    if (_closed) {
      release(paths);
      return;
    }
    _pending.add(paths);
    notifyListeners();
  }

  static Future<void> release(List<String> paths) async {
    // On desktop these are the user's originals, never picker copies.
    if (!LocalFiles.mobile) return;
    for (final path in paths) {
      await LocalFiles.release(path);
    }
  }

  void clear() {
    while (hasFiles) {
      release(take());
    }
  }

  @override
  void dispose() {
    _closed = true;
    channel.setMethodCallHandler(null);
    clear();
    super.dispose();
  }
}
