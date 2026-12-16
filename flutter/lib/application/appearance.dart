import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../data/device_store.dart';

class Appearance extends ChangeNotifier {
  Appearance(this.outbox);
  final Outbox outbox;
  String get _key => 'appearance.${outbox.key}';
  ThemeMode mode = ThemeMode.system;
  bool custom = false;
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
      if (stored != null) {
        final settings = jsonDecode(stored) as Map<String, dynamic>;
        final preset = settings.remove('preset');
        if (preset is String) {
          custom = preset == 'custom';
          if (!custom) mode = ThemeMode.values.byName(preset);
        }
        _colors = Map<String, int>.from(settings);
      }
    } catch (_) {
      // Corrupt visual settings must not block offline login.
    }
  }

  Future<void> setMode(ThemeMode next) =>
      _persist(next: next, useCustom: false);

  Future<void> save(Map<String, int> colors, {ThemeMode? mode, bool? custom}) =>
      _persist(colors: Map.of(colors), next: mode, useCustom: custom);

  // Store the active preset and its colors atomically, in tap order.
  Future<void> _persist({
    Map<String, int>? colors,
    ThemeMode? next,
    bool? useCustom,
  }) {
    final write = _modeWrite.then((_) async {
      final selected = next ?? mode;
      final enabled = useCustom ?? custom;
      await outbox.store.write(
        _key,
        jsonEncode({
          ...colors ?? _colors,
          'preset': enabled ? 'custom' : selected.name,
        }),
      );
      if (_closed) return;
      mode = selected;
      custom = enabled;
      _colors = colors ?? _colors;
      notifyListeners();
    });
    _modeWrite = write.catchError((Object _) {});
    return write;
  }

  bool _closed = false;
  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
