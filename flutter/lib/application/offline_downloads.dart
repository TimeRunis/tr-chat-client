import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/chat_api.dart';
import '../domain/models.dart';
import '../domain/offline_download.dart';

class OfflineDownloads extends ChangeNotifier {
  OfflineDownloads(this.api, {this.onError});

  final ChatApi api;
  final void Function(Object error)? onError;
  final _items = <String, OfflineDownload>{};
  final _cancelling = <String>{};
  String? _next;
  bool loading = false, loadingMore = false;
  String? error;
  bool _closed = false;

  List<OfflineDownload> get items => _items.values.toList()
    ..sort(
      (a, b) => int.tryParse(b.id)?.compareTo(int.tryParse(a.id) ?? 0) ?? 0,
    );
  bool get hasMore => _next != null;
  List<OfflineDownload> get active =>
      items.where((task) => task.active).toList();
  bool cancelling(String id) => _cancelling.contains(id);

  void _merge(OfflineDownload task) {
    final old = _items[task.id];
    if (old != null &&
        const {'completed', 'failed', 'cancelled'}.contains(old.state) &&
        !const {'completed', 'failed', 'cancelled'}.contains(task.state)) {
      return;
    }
    if (old?.updatedAt case final previous?) {
      if (task.updatedAt != null && task.updatedAt!.isBefore(previous)) return;
    }
    _items[task.id] = task;
  }

  Future<void> refresh({bool quiet = false}) async {
    if (_closed || loading || loadingMore) return;
    loading = true;
    error = null;
    if (!quiet) notifyListeners();
    try {
      final page = await api.offlineDownloads();
      if (_closed) return;
      for (final item in page.items) {
        _merge(item);
      }
      _next = page.next;
    } on ChatError catch (e) {
      onError?.call(e);
      error = e.message;
    } finally {
      loading = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> loadMore() async {
    final cursor = _next;
    if (_closed || loading || loadingMore || cursor == null) return;
    loadingMore = true;
    error = null;
    notifyListeners();
    try {
      final page = await api.offlineDownloads(before: cursor);
      if (_closed) return;
      for (final item in page.items) {
        _merge(item);
      }
      _next = page.next;
    } on ChatError catch (e) {
      onError?.call(e);
      error = e.message;
    } finally {
      loadingMore = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<OfflineDownload> submit(
    Conversation room,
    String url, {
    String? name,
  }) async {
    late final OfflineDownload task;
    try {
      task = await api.createOfflineDownload(room, url, name: name);
    } on ChatError catch (e) {
      onError?.call(e);
      rethrow;
    }
    if (!_closed) {
      _items[task.id] = task;
      notifyListeners();
      unawaited(refresh(quiet: true));
    }
    return task;
  }

  void merge(OfflineDownload task) {
    if (_closed) return;
    _merge(task);
    notifyListeners();
  }

  Future<OfflineDownload> cancel(String id) async {
    final current = _items[id];
    if (current == null || !current.cancellable) {
      throw const ChatError(
        '当前任务状态不能取消',
        409,
        null,
        'OFFLINE_DOWNLOAD_NOT_CANCELLABLE',
      );
    }
    if (!_cancelling.add(id)) {
      throw const ChatError('正在取消此任务，请稍候', 409);
    }
    notifyListeners();
    try {
      final task = await api.cancelOfflineDownload(id);
      if (!_closed) {
        _merge(task);
        notifyListeners();
      }
      return task;
    } on ChatError catch (e) {
      onError?.call(e);
      rethrow;
    } finally {
      _cancelling.remove(id);
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
