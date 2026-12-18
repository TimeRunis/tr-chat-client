import 'dart:async';

import '../domain/downloads.dart';

/// Keep a single quiet progress notification for sustained network activity.
/// The one-second delay suppresses flashes from small, fast downloads.
class DownloadNotifications {
  DownloadNotifications(this.downloads, this.publish);
  final Downloads downloads;
  final Future<void> Function(DownloadSummary?) publish;
  Timer? _timer;
  Future<void> _pending = Future.value();
  bool _visible = false;
  bool _closed = false;
  DownloadSummary? _last;
  int _ticks = 0;

  void start() {
    downloads.addListener(_changed);
    _send(null); // Remove a stale notification after an interrupted session.
    _changed();
  }

  void _changed() {
    if (downloads.active.isEmpty) {
      _timer?.cancel();
      _timer = null;
      if (_visible) _send(null);
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      final summary = downloads.summary;
      if (summary.active == 0) {
        _changed();
      } else if (_last != summary || ++_ticks >= 15) {
        _send(summary);
      }
    });
  }

  void _send(DownloadSummary? summary) {
    _last = summary;
    _visible = summary != null;
    _ticks = 0;
    _pending = _pending.then((_) async {
      if (summary != null && (_closed || downloads.active.isEmpty)) return;
      try {
        await publish(summary);
      } catch (_) {
        // A disabled notification channel must never affect a transfer.
        _last = null;
      }
    });
  }

  Future<void> stop() {
    _closed = true;
    downloads.removeListener(_changed);
    _timer?.cancel();
    if (_visible) _send(null);
    return _pending;
  }
}
