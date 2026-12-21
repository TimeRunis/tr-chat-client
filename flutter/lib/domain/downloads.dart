import 'dart:async';

import 'package:flutter/foundation.dart';

import 'models.dart';

enum DownloadAction { pause, resume, cancel }

class DownloadItem {
  DownloadItem(this.file, this.room, {this.thumbnail = false});
  final Attachment file;
  final Conversation room;
  final bool thumbnail;
  String get conversation => room.title;
  int _received = 0;
  int get received => _received;
}

typedef DownloadSummary = ({int active, int waiting, int received, int total});

extension DownloadNumbers on DownloadSummary {
  double get fraction => total == 0 ? 0 : received / total;
  int get percent => (fraction * 100).floor();
}

/// Notifications and the downloads page observe the same account-local queue.
/// Only originals that need a network transfer enter this list.
class Downloads extends ChangeNotifier {
  Downloads({this.onAction});
  final void Function(DownloadItem, DownloadAction)? onAction;
  final _active = <DownloadItem>{};
  final _waiting = <DownloadItem>{};
  final _paused = <DownloadItem>{};
  Timer? _update;
  bool _disposed = false;

  Iterable<DownloadItem> get active => _active;
  Iterable<DownloadItem> get waiting => _waiting;
  Iterable<DownloadItem> get paused => _paused;
  bool get isEmpty => _active.isEmpty && _waiting.isEmpty && _paused.isEmpty;
  DownloadSummary get summary {
    var received = 0, total = 0;
    for (final item in active) {
      if (!item.thumbnail) {
        received += item.received;
        total += item.file.size;
      }
    }
    return (
      active: _active.length,
      waiting: _waiting.length,
      received: received,
      total: total,
    );
  }

  void enqueue(DownloadItem item) {
    if (!_active.contains(item) &&
        !_paused.contains(item) &&
        _waiting.add(item)) {
      _changed();
    }
  }

  void start(DownloadItem item) {
    _waiting.remove(item);
    _paused.remove(item);
    _active.add(item);
    _changed();
  }

  void progress(DownloadItem item, double fraction) {
    item._received = (fraction.clamp(0, 1) * item.file.size).round();
    _changed();
  }

  void remove(DownloadItem item) {
    if (_active.remove(item) || _waiting.remove(item) || _paused.remove(item)) {
      _changed();
    }
  }

  void manage(DownloadAction action, [DownloadItem? item]) {
    if (_disposed) return;
    // Snapshot first: pausing a transfer can free a slot for another one.
    final targets = item != null
        ? [item]
        : [..._waiting, ..._active, ..._paused];
    for (final task in targets) {
      switch (action) {
        case DownloadAction.pause:
          if (!_active.remove(task) && !_waiting.remove(task)) continue;
          _paused.add(task);
        case DownloadAction.resume:
          if (!_paused.remove(task)) continue;
          _waiting.add(task);
        case DownloadAction.cancel:
          if (!_active.remove(task) &&
              !_waiting.remove(task) &&
              !_paused.remove(task)) {
            continue;
          }
      }
      onAction?.call(task, action);
    }
    _update?.cancel();
    _update = null;
    notifyListeners();
  }

  // Avoid rebuilding the chat for each network chunk or cache lookup.
  void _changed() {
    if (_disposed || !hasListeners) return;
    _update ??= Timer(const Duration(milliseconds: 200), () {
      _update = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _update?.cancel();
    super.dispose();
  }
}
