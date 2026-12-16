import 'dart:async';

import 'package:dio/dio.dart';

import '../data/chat_api.dart';
import '../data/chat_repository.dart';
import '../domain/models.dart';
import '../domain/timeline.dart';

class Uploads {
  Uploads(this.repo, this.notify);
  final ChatRepository repo;
  final void Function() notify;
  final _running = <Outgoing, CancelToken>{};
  bool running(Outgoing item) => _running.containsKey(item);

  bool start(Outgoing item) {
    if (_running.containsKey(item)) return false;
    _running[item] = CancelToken();
    return true;
  }

  void finish(Outgoing item) => _running.remove(item);
  Future<void> wait(Outgoing item, Duration delay) async {
    final token = _running[item]!;
    await Future.any([Future<void>.delayed(delay), token.whenCancel]);
    if (token.isCancelled) throw const ChatError('上传已取消', 499);
  }

  void cancel(Outgoing item) => _running[item]?.cancel();
  void reconcile() {
    for (final item in _running.keys) {
      if (repo.closed ||
          repo.rooms[item.roomId]?.room.readOnly == true ||
          repo.rooms[item.roomId]?.room.membership != item.membership ||
          !repo.outbox.items.containsKey(item.clientId)) {
        cancel(item);
      }
    }
  }

  Future<void> prepare(Timeline t, Outgoing item) async {
    final file = item.file!;
    final token = _running[item]!;
    void check() {
      if (token.isCancelled || !repo.live(t) || !t.pending.contains(item)) {
        throw const ChatError('上传已取消', 499);
      }
    }

    void progress(double value) {
      if (token.isCancelled || !repo.owns(t)) return;
      if ((value - file.progress).abs() >= .01 || value == 1) {
        file.progress = value;
        notify();
      }
    }

    // Older clients applied the Photoshop image MIME to documents. Changing
    // an upload's parameters requires a fresh ID. Keep ready/bound IDs intact.
    if (file.fileId == null &&
        isPhotoshopDocument(file.name) &&
        file.mime != binaryMediaType) {
      file.mime = binaryMediaType;
      if (file.attempted) {
        file.uploadId = ChatApi.newId();
        file.attempted = false;
        await repo.outbox.save();
      }
    }
    var query = file.attempted;
    var replaced = false;
    while (true) {
      check();
      try {
        file.attempted = true;
        final status = await repo.api.files.upload(
          item,
          check: query,
          token: token,
          progress: progress,
        );
        check();
        switch (status.state) {
          case 'bound':
          case 'ready':
            if (status.fileId == null) {
              throw const ChatError('上传结果缺少文件编号', 400);
            }
            file.fileId = status.fileId;
            await repo.outbox.save();
            check();
            return;
          case 'uploading':
            query = true;
            await wait(item, status.retryAfter ?? const Duration(seconds: 2));
          case 'deleted':
          case 'deleting':
            if (replaced) throw const ChatError('上传记录已过期，请重试', 409);
            replaced = true;
            file.uploadId = ChatApi.newId();
            file.fileId = null;
            file.progress = 0;
            await repo.outbox.save();
            query = false;
          default:
            throw const ChatError('无法识别上传状态', 400);
        }
      } on ChatError catch (e) {
        if (!query || e.status != 404) rethrow;
        final rows = await repo.api.list(ids: [item.roomId]);
        check();
        if (!rows.any(
          (r) =>
              r['conversationId'] == item.roomId &&
              r['readOnly'] != true &&
              r['membershipId'] == item.membership,
        )) {
          throw const ChatError('当前加入身份已失效', 403);
        }
        query = false;
      }
    }
  }
}
