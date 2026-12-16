import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/device_store.dart';

class PerformanceSettings extends ChangeNotifier {
  PerformanceSettings(this.outbox);
  final Outbox outbox;
  String get _key => 'performance.${outbox.key}';
  bool autoplay = true;
  bool glass = true;
  bool animations = true;
  static const defaultMs = 400, minMs = 100, maxMs = 1000;
  int durationMs = defaultMs;
  bool _closed = false;
  Future<void> _saving = Future.value();

  Future<void> restore() async {
    try {
      final data = jsonDecode(await outbox.store.read(_key) ?? '{}');
      autoplay = data['autoplay'] != false;
      glass = data['glass'] != false;
      animations = data['animations'] != false;
      if (data['durationMs'] case final int ms) {
        durationMs = ms.clamp(minMs, maxMs);
      }
    } catch (_) {
      // Preferences must not prevent offline startup.
    }
  }

  Future<void> save({
    bool? autoplay,
    bool? glass,
    bool? animations,
    int? durationMs,
  }) {
    final task = _saving.then((_) async {
      final next = autoplay ?? this.autoplay;
      final blur = glass ?? this.glass;
      final enabled = animations ?? this.animations;
      final ms = (durationMs ?? this.durationMs).clamp(minMs, maxMs);
      await outbox.store.write(
        _key,
        jsonEncode({
          'autoplay': next,
          'glass': blur,
          'animations': enabled,
          'durationMs': ms,
        }),
      );
      if (_closed) return;
      this.autoplay = next;
      this.glass = blur;
      this.animations = enabled;
      this.durationMs = ms;
      notifyListeners();
    });
    _saving = task.catchError((Object _) {});
    return task;
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
