part of 'chat_repository.dart';

/// One upgrade per server/account. The saved upper bounds are captured before
/// the first sync, so a fresh install never opts in as new messages arrive.
class CacheOptimization {
  CacheOptimization._(this._repo);
  final ChatRepository _repo;
  AttachmentCache get _cache => _repo.cache!;
  final _remaining = <({String id, String membership, int before})>[];
  bool pending = false, started = false, running = false;
  int updated = 0, missing = 0, skipped = 0, copies = 0, bytes = 0;
  int get roomsLeft => _remaining.length;

  Future<void> prepare() async {
    if (_repo.cache == null || running || pending) return;
    final state = _cache.workspace.attachmentUpgrade;
    if (state != null) {
      if (state['done'] == true) return;
      if (state['rooms'] is! List) return;
      for (final item in state['rooms']) {
        if (item case [String id, String membership, int before]) {
          _remaining.add((id: id, membership: membership, before: before));
        }
      }
      started = state['started'] == true;
      int count(String key) => state[key] is int ? state[key] : 0;
      updated = count('updated');
      missing = count('missing');
      skipped = count('skipped');
      copies = count('copies');
      bytes = count('bytes');
      pending = true;
      return;
    }
    for (final t in _repo.rooms.values) {
      final room = t.room;
      if (room.readOnly) continue;
      final last = _cache.messages
          .page(room, onlyFiles: true, limit: 1)
          .firstOrNull;
      final entry = _cache.workspace
          .files(room, FileCategory.all, null)
          .firstOrNull;
      final latest = max(last?.seq ?? 0, entry?.seq ?? 0);
      if (latest > 0) {
        _remaining.add((
          id: room.id,
          membership: room.membership,
          before: latest + 1,
        ));
      }
    }
    try {
      pending = _remaining.isNotEmpty || await _cache.hasCompletedAttachments;
    } on FileSystemException {
      // An inaccessible cache must not prevent sign-in.
      return;
    }
    if (!_save()) pending = false;
  }

  bool _save() => _cache.workspace.saveAttachmentUpgrade(
    !pending
        ? {'done': true}
        : {
            'rooms': [
              for (final room in _remaining)
                [room.id, room.membership, room.before],
            ],
            'started': started,
            'updated': updated,
            'missing': missing,
            'skipped': skipped,
            'copies': copies,
            'bytes': bytes,
          },
  );

  void _checkpoint() {
    if (!_save()) throw const ChatError('无法保存优化进度，请检查存储空间');
  }

  void finish() {
    if (!_cache.workspace.saveAttachmentUpgrade({'done': true})) {
      throw const ChatError('无法保存优化状态，请检查存储空间');
    }
    pending = false;
    _remaining.clear();
  }

  // Merge local message and file-list pages without creating a message for a
  // file-only row. Bound each history request to at most 100 sequence numbers.
  List<ForwardSource> _page(Conversation room, int before) {
    final messages = _cache.messages.page(
      room,
      before: before,
      onlyFiles: true,
      limit: 64,
    );
    final files = _cache.workspace.files(room, FileCategory.all, before);
    final bySeq = <int, ForwardSource>{
      for (final item in files) item.seq: item,
    };
    for (final m in messages) {
      if (m.file != null &&
          (m.file!.contentHash != null ||
              bySeq[m.seq]?.file?.contentHash == null)) {
        bySeq[m.seq] = m;
      }
    }
    final rows = bySeq.values.toList()..sort((a, b) => b.seq.compareTo(a.seq));
    return rows
        .take(64)
        .takeWhile((item) => rows.first.seq - item.seq < 100)
        .toList();
  }

  Future<void> run({void Function(String, double?)? progress}) async {
    if (!pending ||
        running ||
        !_repo.loaded ||
        _repo.closed ||
        _cache.localOnly) {
      throw const ChatError('请在连接服务器后继续优化');
    }
    running = started = true;
    final generation = _cache.messages.generation;
    try {
      _checkpoint();
      while (_remaining.isNotEmpty) {
        if (_repo.closed ||
            _cache.localOnly ||
            generation != _cache.messages.generation) {
          throw const ChatError('缓存或连接已变化，请重新尝试');
        }
        final cursor = _remaining.last;
        final t = _repo.rooms[cursor.id];
        if (t == null ||
            !_repo.live(t) ||
            t.room.membership != cursor.membership) {
          _remaining.removeLast();
          skipped++;
          _checkpoint();
          continue;
        }
        final room = t.room;
        final page = _page(room, cursor.before);
        if (page.isEmpty) {
          _remaining.removeLast();
          _checkpoint();
          continue;
        }
        progress?.call('正在更新附件信息，剩余 $roomsLeft 个会话', null);
        final targets = page.where(
          (m) => m.file!.contentHash == null && !m.file!.isInvalid,
        );
        final remote = <int, Message>{};
        if (targets.isNotEmpty) {
          try {
            final response = await _repo.api.history(
              room.id,
              before: targets.first.seq + 1,
              limit: targets.first.seq - targets.last.seq + 1,
            );
            for (final m in response.items) {
              if (m.roomId == room.id && !m.recalled) remote[m.seq] = m;
            }
          } on ChatError catch (e) {
            if (e.status != 403 && e.status != 404) rethrow;
          }
        }
        if (_repo.closed ||
            _cache.localOnly ||
            generation != _cache.messages.generation) {
          throw const ChatError('缓存或连接已变化，请重新尝试');
        }
        for (final local in page) {
          if (!_repo.live(t) ||
              t.room.membership != cursor.membership ||
              local.seq < t.room.visibleFrom ||
              t.isRecalled(local.messageId)) {
            skipped++;
            continue;
          }
          if (generation != _cache.messages.generation) break;
          final file = local.file!;
          final fresh = remote[local.seq];
          final source = file.contentHash != null ? file : fresh?.file;
          if (source == null ||
              file.isInvalid ||
              (file.contentHash == null && fresh?.id != local.messageId) ||
              source.id != file.id ||
              source.size != file.size ||
              source.isInvalid) {
            skipped++;
            continue;
          }
          if (source.contentHash == null) {
            missing++;
            continue;
          }
          final enriched = file.contentHash != null
              ? file
              : Attachment.fromJson({
                  ...file.toJson(),
                  'sha256': source.contentHash,
                  'sha256Source': source.sha256Source,
                });
          final changedMessage = _patch(
            _cache.messages,
            t.room,
            local,
            enriched,
          );
          final changedEntry = _patch(
            _cache.workspace,
            t.room,
            local,
            enriched,
          );
          if (changedMessage || changedEntry) updated++;
          final known = t.knownAt(local.seq);
          if (known != null &&
              known.id == local.messageId &&
              known.file?.id == file.id &&
              known.file?.contentHash == null &&
              !known.recalled) {
            t.applyVersion(
              Message.fromJson({
                ...known.toJson(),
                'file': {
                  ...known.file!.toJson(),
                  'sha256': source.contentHash,
                  'sha256Source': source.sha256Source,
                },
              }),
            );
          }
          // Publish already-local bytes for other conversations, even if the
          // user next opens a forwarded copy first. lookup never downloads.
          try {
            await _cache.lookup(room, enriched);
            if (file.image || file.video) {
              await _cache.lookup(room, enriched, thumb: true);
            }
          } on FileSystemException {
            skipped++;
          } on ChatError {
            skipped++;
          }
        }
        if (_repo.closed || generation != _cache.messages.generation) {
          throw const ChatError('缓存或连接已变化，请重新尝试');
        }
        _remaining.last = (
          id: cursor.id,
          membership: cursor.membership,
          before: page.last.seq,
        );
        _checkpoint();
      }
      progress?.call('正在查找重复缓存', null);
      final result = await _cache.consolidate(
        progress: (n, total) =>
            progress?.call('正在核对本地文件  $n / $total', n / total),
        onRemoved: (size) {
          copies++;
          bytes += size;
          _checkpoint();
        },
      );
      skipped += result.skipped;
      finish();
    } finally {
      running = false;
    }
  }

  // Update only the hash fields of the exact existing row. A concurrent edit,
  // recall, membership change or cache clear must never be undone.
  bool _patch(
    CacheDatabase store,
    Conversation room,
    ForwardSource local,
    Attachment file,
  ) {
    final (table, column) = store == _cache.messages
        ? ('messages', 'payload')
        : ('files', 'entry');
    return store.access(false, (db) {
      db.execute(
        '''
        UPDATE $table SET $column=json_set($column,'\$.file.sha256',?,'\$.file.sha256Source',?)
        WHERE room=? AND membership=? AND seq=? AND json_valid($column)
          AND json_extract($column,'\$.messageId')=?
          AND json_extract($column,'\$.file.fileId')=?
          AND json_extract($column,'\$.file.size')=?
          AND (length(coalesce(json_extract($column,'\$.file.sha256'),''))<>64
            OR json_extract($column,'\$.file.sha256') GLOB '*[^a-fA-F0-9]*')
      ''',
        [
          file.contentHash,
          file.sha256Source,
          room.id,
          room.membership,
          local.seq,
          local.messageId,
          file.id,
          '${file.size}',
        ],
      );
      return db.updatedRows > 0;
    });
  }
}
