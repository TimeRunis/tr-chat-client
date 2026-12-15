import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../data/device_store.dart';

class Appearance extends ChangeNotifier {
  Appearance(this.outbox);
  final Outbox outbox;
  String get _key => 'appearance.${outbox.key}';
  ThemeMode mode = ThemeMode.system;
  Future<void> _modeWrite = Future.value();
  Map<String, int> _colors = {};
  Map<String, int> get colors => Map.unmodifiable(_colors);
  Future<void> restore() async {
    try {
      final name = await outbox.store.read('$_key.mode');
      if (name != null) mode = ThemeMode.values.byName(name);
    } catch (_) {
      // A missing or obsolete mode must not discard the color overrides.
    }
    try {
      final stored = await outbox.store.read(_key);
      if (stored != null) _colors = Map<String, int>.from(jsonDecode(stored));
    } catch (_) {
      // Corrupt visual settings must not block offline login.
    }
  }

  Future<void> setMode(ThemeMode next) {
    final write = _modeWrite.then((_) async {
      await outbox.store.write('$_key.mode', next.name);
      mode = next;
    });
    _modeWrite = write.catchError((Object _) {});
    return write;
  }

  Future<void> save(Map<String, int> colors) async {
    await outbox.store.write(_key, colors.isEmpty ? null : jsonEncode(colors));
    _colors = Map.of(colors);
    notifyListeners();
  }
}
