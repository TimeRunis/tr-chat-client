part of 'attachment_cache.dart';

typedef _DiskCopy = ({File file, FileStat stat, CacheKind kind});
typedef DuplicateResult = ({int copies, int bytes, int skipped});

extension CacheDuplicates on AttachmentCache {
  Future<bool> get hasCompletedAttachments =>
      _copies().isEmpty.then((empty) => !empty);

  bool _busy(File file) => _jobs.values.any(
    (job) =>
        job.local.scope == p.basename(file.parent.parent.path) &&
        job.local.id == p.basename(file.parent.path),
  );

  // Walk only regular completed attachments. Never traverse a symlink or
  // inspect the avatar, outbox, picker, export or incomplete transfer files.
  Stream<_DiskCopy> _copies({void Function()? onSkipped}) async* {
    await for (final scope in _folders(root)) {
      if (p.basename(scope.path) == AttachmentCache._avatarScope) continue;
      await for (final folder in _folders(scope)) {
        try {
          final info = File(p.join(folder.path, 'info.json'));
          final kind =
              await FileSystemEntity.type(info.path, followLinks: false) ==
                  FileSystemEntityType.file
              ? await _originalKind(info)
              : CacheKind.file;
          await for (final file in folder.list(followLinks: false)) {
            if (_closed) return;
            if (file is! File) continue;
            final name = p.basename(file.path);
            final thumb = name == 'thumb';
            if (!thumb &&
                (name.endsWith('.part') ||
                    !RegExp(r'^original(?:\.[a-z0-9]{1,10})?$')
                        .hasMatch(name))) {
              continue;
            }
            if (_busy(file)) {
              onSkipped?.call();
              continue;
            }
            final stat = await file.stat();
            if (stat.type != FileSystemEntityType.file || stat.size < 1) {
              continue;
            }
            yield (
              file: file,
              stat: stat,
              kind: thumb ? CacheKind.thumbnail : kind,
            );
          }
        } on FileSystemException {
          onSkipped?.call();
        }
      }
    }
  }

  bool _unchanged(_DiskCopy copy) {
    if (_closed ||
        _busy(copy.file) ||
        FileSystemEntity.typeSync(
              copy.file.parent.parent.path,
              followLinks: false,
            ) !=
            FileSystemEntityType.directory ||
        FileSystemEntity.typeSync(copy.file.parent.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        FileSystemEntity.typeSync(copy.file.path, followLinks: false) !=
            FileSystemEntityType.file) {
      return false;
    }
    final stat = copy.file.statSync();
    return stat.size == copy.stat.size && stat.modified == copy.stat.modified;
  }

  Future<DuplicateResult> consolidate({
    void Function(int, int)? progress,
    void Function(int)? onRemoved,
  }) async {
    if (_optimizing || _clearing.isNotEmpty || _closed) {
      throw const ChatError('缓存正在使用中', 409);
    }
    _optimizing = true;
    var count = 0, bytes = 0, skipped = 0;
    try {
      final groups = <(CacheKind, int), List<_DiskCopy>>{};
      await for (final copy in _copies(onSkipped: () => skipped++)) {
        (groups[(copy.kind, copy.stat.size)] ??= []).add(copy);
      }
      final candidates = groups.values.where((list) => list.length > 1);
      final total = candidates.fold<int>(0, (sum, list) => sum + list.length);
      int checked = 0;
      for (final group in candidates) {
        final verified = <String, _DiskCopy>{};
        for (final copy in group) {
          if (_closed) throw const ChatError('会话已结束', 499);
          progress?.call(++checked, total);
          try {
            final hash = await attachmentDigest(copy.file.path);
            if (!_unchanged(copy)) {
              skipped++;
              continue;
            }
            final kept = verified[hash];
            if (kept == null || !_unchanged(kept)) {
              verified[hash] = copy;
              continue;
            }
            // No asynchronous gap between the final stat, the committed
            // redirects and the unlink. A crash can leave an extra copy,
            // never an alias pointing to the file about to be removed.
            final shared = copy.kind == CacheKind.thumbnail
                ? null
                : 'original:${copy.kind.name}:${copy.stat.size}:$hash';
            if (!_index.redirect(
              copy.file,
              kept.file,
              kept.stat,
              copy.kind.name,
              hash,
              shared,
            )) {
              skipped++;
              continue;
            }
            copy.file.deleteSync();
            count++;
            bytes += copy.stat.size;
            onRemoved?.call(copy.stat.size);
          } on FileSystemException {
            skipped++;
          }
        }
      }
      return (copies: count, bytes: bytes, skipped: skipped);
    } finally {
      _optimizing = false;
    }
  }
}
