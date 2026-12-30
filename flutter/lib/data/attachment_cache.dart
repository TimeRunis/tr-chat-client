import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/downloads.dart';
import '../domain/models.dart';
import 'attachment_index.dart';
import 'chat_api.dart';
import 'file_api.dart';
import 'local_thumbnail.dart';
import 'message_cache.dart';
import 'workspace_cache.dart';

part 'cache_duplicates.dart';

enum CacheKind { image, video, file, thumbnail, messages }

typedef _Key = ({String scope, String id, CacheKind kind});

CacheKind _kind(String? mediaType) {
  if (mediaType?.startsWith('image/') == true) return CacheKind.image;
  if (mediaType?.startsWith('video/') == true) return CacheKind.video;
  return CacheKind.file;
}

class _Transfer {
  _Transfer(this.item, this.local);
  final DownloadItem item;
  final _Key local;
  CancelToken token = CancelToken();
  bool running = false, paused = false, cancelled = false;
  bool succeeded = false;
  final result = Completer<File>();
  final listeners = <void Function(double)>{};
  late final Future<void> Function() run;
  File? source;
  void progress(double value) {
    for (final listener in listeners) {
      listener(value);
    }
  }
}

/// Each account has a private index. Memberships own references and requests,
/// not exclusive copies of the same verified bytes.
class AttachmentCache {
  AttachmentCache(this.root, FileApi files) : _files = files, localOnly = false;
  AttachmentCache.forCleanup(this.root) : _files = null, localOnly = true;
  final Directory root;
  late final downloads = Downloads(onAction: _manage);
  final FileApi? _files;
  late final messages = MessageCache(root);
  late final workspace = WorkspaceCache(root);
  List<Json> get downloadedFiles => workspace.downloadedFiles();
  void removeDownloadedFile(String id) => workspace.removeDownloadedFile(id);
  late final _index = AttachmentIndex(root);
  final _publishing = <String, Future<void>>{};
  final _checking = <String, Future<String>>{};
  bool localOnly;
  static const uncached = ChatError('文件尚未缓存，连接服务器后可查看', 409);
  static const unavailable = ChatError('私聊已结束，此文件未缓存到本机', 409);
  static const invalid = ChatError('附件已失效，本机没有完整缓存', 410, null, 'FILE_INVALID');
  final _avatars = <String, Future<Uint8List>>{};
  static final _avatarScope = _hash('avatars');
  int _avatarGeneration = 0;
  int _mediaGeneration = 0;
  int get mediaGeneration => _mediaGeneration;

  Future<Uint8List> avatar(String url) {
    return _avatars.putIfAbsent(
      url,
      () => _avatar(url, _avatarGeneration).whenComplete(() {
        _avatars.remove(url);
      }),
    );
  }

  Future<Uint8List> _avatar(String url, int generation) async {
    final target = File(
      p.join(root.path, _avatarScope, _hash(url), 'original.png'),
    );
    final versioned = url.contains('?v=');
    if (_closed) throw uncached;
    if (versioned && await target.exists()) {
      final bytes = await target.readAsBytes();
      if (bytes.isNotEmpty) return bytes;
    }
    if (_closed || localOnly) throw uncached;
    final bytes = await _files!.avatar(url);
    if (!versioned ||
        bytes.isEmpty ||
        _closed ||
        _clearing.contains(CacheKind.image) ||
        generation != _avatarGeneration) {
      return bytes;
    }
    final partial = File('${target.path}.part');
    try {
      await target.parent.create(recursive: true);
      await partial.writeAsBytes(bytes, flush: true);
      if (!_closed && generation == _avatarGeneration) {
        await partial.rename(target.path);
      }
    } on FileSystemException {
      // The downloaded avatar is still usable if disk caching fails.
    } finally {
      if (await partial.exists()) await partial.delete();
    }
    return bytes;
  }

  final _clearing = <CacheKind>{};
  final _jobs = <_Key, _Transfer>{};
  // Insertion-ordered sets keep promotion and removal cheap on long syncs.
  final _waiting = <_Key>{};
  final _interactive = <_Key>{};
  final _suppressed = <_Key>{};
  static const _cancelled = ChatError('传输已取消', 499);
  final _removed = <String>{};
  bool _closed = false;
  int _running = 0;
  void Function(ChatError)? onError;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString().substring(0, 32);
  static Future<Directory> directory(String key) async => Directory(
    p.join(
      (await getApplicationSupportDirectory()).path,
      'attachments',
      _hash(key),
    ),
  );

  String _scope(Conversation room) =>
      _hash(jsonEncode([room.id, room.membership]));
  _Key _localKey(Conversation room, Attachment file, bool thumb) => (
    scope: _scope(room),
    id: _hash(file.id),
    kind: thumb ? CacheKind.thumbnail : _kind(file.mediaType),
  );

  String _reference(_Key key, Attachment file) =>
      '${key.kind.name}:${key.scope}:${key.id}:${file.size}';

  String _content(Attachment file, bool thumb, String digest) =>
      '${thumb ? 'thumb' : 'original'}:${_kind(file.mediaType).name}:${file.size}:$digest';

  _Key _key(Conversation room, Attachment file, bool thumb) {
    final digest = file.contentHash;
    if (digest == null) return _localKey(room, file, thumb);
    return (
      scope: 'shared',
      id: _content(file, thumb, digest),
      kind: thumb ? CacheKind.thumbnail : _kind(file.mediaType),
    );
  }

  File _target(_Key key, Attachment file) {
    final ext = p.extension(file.name).toLowerCase();
    final suffix = RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(ext) ? ext : '';
    return File(
      p.join(
        root.path,
        key.scope,
        key.id,
        key.kind == CacheKind.thumbnail ? 'thumb' : 'original$suffix',
      ),
    );
  }

  void _check(_Key key) {
    if (_clearing.contains(key.kind)) {
      throw const ChatError('正在清理缓存', 499);
    }
    if (_closed || _removed.contains(key.scope)) {
      throw const ChatError('会话已失效', 499);
    }
  }

  Future<File?> lookup(
    Conversation room,
    Attachment file, {
    bool thumb = false,
  }) async {
    final key = _localKey(room, file, thumb);
    _check(key);
    final reference = _reference(key, file);
    final digest = file.contentHash;
    if (digest != null) {
      final hit = await _index.find(_content(file, thumb, digest));
      _check(key);
      if (hit != null) return hit;
    }
    // Fall back to this attachment for older caches and messages that
    // predate hashes. Never use a different ID's name or size as proof.
    final linked = await _index.find(
      reference,
      expected: thumb ? null : digest,
    );
    _check(key);
    if (linked != null) {
      // Earlier previews were indexed by their own bytes. Key them by
      // original content when the server later supplies that hash.
      if (digest != null) {
        _index.alias(reference, _content(file, thumb, digest), digest);
      }
      return linked;
    }
    final target = _target(key, file);
    final stat = await target.stat();
    _check(key);
    if (stat.type == FileSystemEntityType.notFound) {
      final kept = await _index.find(
        AttachmentIndex.diskRef(target),
        expected: thumb ? null : digest,
      );
      _check(key);
      if (kept == null || (!thumb && await kept.length() != file.size)) {
        return null;
      }
      if (digest != null) {
        _index.alias(
          AttachmentIndex.diskRef(target),
          _content(file, thumb, digest),
          digest,
        );
      }
      return kept;
    }
    if (stat.type != FileSystemEntityType.file ||
        stat.size < 1 ||
        (thumb ? stat.size > 8 * 1024 * 1024 : stat.size != file.size)) {
      return null;
    }
    if (digest == null) return target;
    return _publish(key, file, target, digest);
  }

  Future<File> _commit(
    _Key key,
    Attachment file,
    File input,
    _Transfer job,
  ) async {
    if (key.kind != CacheKind.thumbnail) {
      await File(
        p.join(input.parent.path, 'info.json'),
      ).writeAsString(jsonEncode({'mediaType': file.mediaType}), flush: true);
    }
    _check(key);
    if (job.token.isCancelled) throw _cancelled;
    return input.rename(_target(key, file).path);
  }

  // Only publish a shared entry for a digest supplied by the message.
  // A download checks it while streaming. Locally imported files and
  // complete partials are verified once before sharing.
  Future<File?> _publish(
    _Key key,
    Attachment file,
    File input,
    String digest, {
    _Transfer? job,
    String? receivedDigest,
  }) async {
    final staged = job != null;
    final thumb = key.kind == CacheKind.thumbnail;
    if (!thumb) {
      final actual =
          receivedDigest ??
          await _checking.putIfAbsent(
            input.path,
            () => attachmentDigest(input.path).whenComplete(() {
              _checking.remove(input.path);
            }),
          );
      if (actual != digest) {
        if (!staged) return null;
        await input.delete();
        throw const ChatError('文件校验失败，请重新下载');
      }
    }
    final shared = _content(file, thumb, digest);
    final previous = _publishing[shared];
    final done = Completer<void>();
    _publishing[shared] = done.future;
    try {
      if (previous != null) await previous;
      final existing = await _index.find(shared);
      _check(key);
      if (job?.token.isCancelled == true) throw _cancelled;
      final ref = _reference(key, file);
      if (existing != null && _index.alias(shared, ref, digest)) {
        if (staged) await input.delete();
        return existing;
      }
      final target = staged ? await _commit(key, file, input, job) : input;
      final stat = await target.stat();
      _check(key);
      _index.record(target, stat, key.kind.name, digest, [shared, ref]);
      return target;
    } finally {
      if (_publishing[shared] == done.future) _publishing.remove(shared);
      done.complete();
    }
  }

  Future<Uint8List> thumbnail(Conversation room, Attachment file) async {
    if (localOnly || room.readOnly || file.isInvalid) {
      final existing = await lookup(room, file, thumb: true);
      if (existing == null && file.isInvalid) throw invalid;
      if (existing == null) throw room.readOnly ? unavailable : uncached;
      return existing.readAsBytes();
    }
    return (await _get(room, file, thumb: true)).readAsBytes();
  }

  Future<File> original(
    Conversation room,
    Attachment file, {
    void Function(double)? progress,
    bool background = false,
  }) async {
    // A cached original should never wait behind a network download.
    final cached = await lookup(room, file);
    if (cached != null) return cached;
    if (file.isInvalid) throw invalid;
    if (room.readOnly) throw unavailable;
    if (localOnly) throw uncached;
    return _get(room, file, progress: progress, background: background);
  }

  Future<void> warm(
    Conversation room,
    Attachment file, {
    File? source,
    Uint8List? preview,
  }) async {
    if (_closed ||
        file.isInvalid ||
        room.readOnly ||
        (localOnly && source == null)) {
      return;
    }
    Future<void> fill(bool thumb) async {
      try {
        await _get(
          room,
          file,
          thumb: thumb,
          background: true,
          source: thumb ? null : source,
          preview: thumb ? preview : null,
        );
      } on ChatError catch (e) {
        if (e.status == 401 || e.status == 403) onError?.call(e);
      } on Exception {
        // Opening the file can retry failed speculative downloads.
      }
    }

    await Future.wait([
      fill(false),
      if ((!localOnly || preview != null) && (file.video || file.image))
        fill(true),
    ]);
  }

  Future<File> _get(
    Conversation room,
    Attachment file, {
    bool thumb = false,
    bool background = false,
    File? source,
    Uint8List? preview,
    void Function(double)? progress,
  }) async {
    final key = _key(room, file, thumb);
    final local = _localKey(room, file, thumb);
    _check(local);
    if (!thumb) {
      if (background && source == null && _suppressed.contains(key)) {
        throw _cancelled;
      }
      _suppressed.remove(key);
      final prior = _jobs[key];
      if (prior != null && prior.cancelled) {
        // Let the old writer finish closing its file before a manual retry.
        await prior.result.future.then<void>((_) {}, onError: (Object _) {});
        _check(local);
      }
    }
    // A history refresh can add or correct the digest of an existing file ID
    // while that ID still owns its .part file.
    final owner =
        _jobs[key] ??
        _jobs[local] ??
        _jobs.values.where((job) => job.local == local).firstOrNull;
    if (owner != null && owner != _jobs[key]) {
      if (!background && owner.paused) {
        downloads.manage(DownloadAction.resume, owner.item);
      }
      await owner.result.future;
      _check(local);
      final hit = await lookup(room, file, thumb: thumb);
      if (hit != null) return hit;
    }
    final job = _jobs.putIfAbsent(key, () {
      final next = _Transfer(DownloadItem(file, room, thumbnail: thumb), local);
      next.run = () async {
        next.running = true;
        try {
          final target = await lookup(room, file, thumb: thumb);
          final value =
              target ?? await _write(room, file, local, next, preview);
          _check(local);
          next.succeeded = true;
          next.result.complete(value);
        } catch (e, s) {
          if (next.cancelled) {
            next.result.completeError(_cancelled);
          } else if (next.token.isCancelled) {
            // Pause closes the stream, not the shared future. A rapid resume
            // must wait until the previous writer has flushed the partial.
            next.token = CancelToken();
            if (!next.paused) _scheduleResume(key);
          } else {
            next.result.completeError(e, s);
          }
        } finally {
          next.running = false;
          if (next.result.isCompleted) {
            if (!thumb && !file.image && next.succeeded) {
              workspace.saveDownloadedFile(room, file);
            }
            downloads.remove(next.item);
            _jobs.remove(key);
          }
        }
      };

      if (thumb) {
        // FileApi already limits network thumbnail traffic to two requests.
        downloads.start(next.item);
        unawaited(next.run());
      } else {
        _waiting.add(key);
        if (source == null) unawaited(_checkWaiting(key, next, room));
      }
      return next;
    });
    if (progress != null) job.listeners.add(progress);
    if (!thumb) {
      // An upload can be acknowledged after a summary queued its file.
      // Reuse that job, but copy the staged original without a network slot.
      if (source != null) {
        job.source = source;
        downloads.remove(job.item);
        _interactive.remove(key);
        job.paused = false;
        _waiting.remove(key);
        if (!job.running) unawaited(job.run());
      } else if (!background && job.paused) {
        downloads.manage(DownloadAction.resume, job.item);
      } else if (!background && _waiting.contains(key)) {
        _interactive.add(key);
      }
      _pump();
    }
    try {
      final value = await job.result.future;
      _check(local);
      return value;
    } on ChatError catch (error) {
      // A different membership may have lost permission while we waited.
      // Retry with this message's own ID, never bypass a manual cancellation.
      if (job.local == local ||
          !(error.status == 403 ||
              error.status == 404 ||
              error.status == 410 ||
              (error.status == 499 && _removed.contains(job.local.scope)))) {
        rethrow;
      }
      _check(local);
      return _get(
        room,
        file,
        thumb: thumb,
        background: background,
        source: source,
        preview: preview,
        progress: progress,
      );
    } finally {
      if (progress != null) job.listeners.remove(progress);
    }
  }

  // The management page may reuse a local preview, but must never trigger a
  // new download just by showing an item that the user paused or cancelled.
  Future<File?> downloadPreview(DownloadItem item) async {
    _check(_localKey(item.room, item.file, true));
    final key = _key(item.room, item.file, true);
    final pending = _jobs[key];
    return pending == null
        ? lookup(item.room, item.file, thumb: true)
        : pending.result.future;
  }

  void _manage(DownloadItem item, DownloadAction action) {
    final key = _key(item.room, item.file, false);
    final job = _jobs[key];
    if (job == null || job.item != item || job.cancelled || _closed) return;
    switch (action) {
      case DownloadAction.pause:
        job.paused = true;
        _waiting.remove(key);
        _interactive.remove(key);
        if (job.running) job.token.cancel();
      case DownloadAction.resume:
        job.paused = false;
        if (!job.running) _scheduleResume(key);
      case DownloadAction.cancel:
        _suppressed.add(key);
        _stopJob(key, job);
    }
    _pump();
  }

  void _scheduleResume(_Key key) {
    _waiting.add(key);
    _interactive.add(key);
  }

  void _stopJob(_Key key, _Transfer job) {
    job.cancelled = true;
    _interactive.remove(key);
    _waiting.remove(key);
    downloads.remove(job.item);
    if (job.running) {
      job.token.cancel();
    } else {
      _jobs.remove(key);
      job.result.completeError(_cancelled);
    }
  }

  // A queued prefetch may already exist on disk, especially after a restart.
  // Keep cache hits out of the network list even behind a long-running file.
  Future<void> _checkWaiting(_Key key, _Transfer job, Conversation room) async {
    await Future<void>.value();
    if (!_waiting.contains(key)) return;
    try {
      final cached = await lookup(room, job.item.file);
      if (_jobs[key] != job || !_waiting.contains(key)) return;
      if (cached == null) {
        downloads.enqueue(job.item);
      } else {
        _interactive.remove(key);
        _waiting.remove(key);
        _jobs.remove(key);
        job.result.complete(cached);
        _pump();
      }
    } on Exception {
      // The transfer will retry its disk check when it reaches the front.
    }
  }

  void _pump() {
    // Prefetch stays serial. A preview can start alongside a slow transfer,
    // without allowing a second prefetch to take the interactive slot.
    if (_waiting.isEmpty || _running >= 2) return;
    if (_running != 0 && _interactive.isEmpty) return;
    final key = _interactive.isEmpty ? _waiting.first : _interactive.first;
    _interactive.remove(key);
    _waiting.remove(key);
    final job = _jobs[key]!;
    _running++;
    job.run().whenComplete(() {
      _running--;
      _pump();
    });
  }

  Future<File> _write(
    Conversation room,
    Attachment file,
    _Key key,
    _Transfer job,
    Uint8List? preview,
  ) async {
    final source = job.source;
    final target = _target(key, file);
    final partial = File('${target.path}.part');
    String? receivedDigest;
    if (localOnly && source == null && preview == null) throw uncached;
    await target.parent.create(recursive: true);
    try {
      _check(key);
      if (key.kind == CacheKind.thumbnail) {
        Uint8List? bytes;
        try {
          bytes = preview ?? await _files!.thumbnail(file.id, job.token);
        } on ChatError catch (e) {
          if (e.status != 404 && !e.transient) rethrow;
          _check(key);
          // A missing preview must never start or wait for an original.
          final local = await lookup(room, file);
          if (local == null) rethrow;
          _check(key);
          bytes = await localThumbnail(local, video: file.video);
        }
        if (bytes == null || bytes.isEmpty) throw const ChatError('无缩略图', 404);
        _check(key);
        await partial.writeAsBytes(bytes, flush: true);
      } else {
        if (source != null) {
          if ((await source.stat()).size != file.size) throw uncached;
          await source.copy(partial.path);
        } else {
          if (job.token.isCancelled) throw _cancelled;
          downloads.start(job.item);
          void progress(double value) {
            if (job.token.isCancelled) return;
            downloads.progress(job.item, value);
            job.progress(value);
          }

          for (var attempt = 0; ; attempt++) {
            _check(key);
            if (job.token.isCancelled) throw _cancelled;
            if (localOnly) throw uncached;
            try {
              receivedDigest = await _files!.download(
                file,
                partial,
                job.token,
                progress,
              );
              if (job.token.isCancelled) throw _cancelled;
              break;
            } on ChatError catch (e) {
              if (attempt >= 2 || (e.status != 503 && e.status != 429)) rethrow;
              await Future.any([
                job.token.whenCancel,
                Future<void>.delayed(
                  e.retryAfter ?? const Duration(seconds: 1),
                ),
              ]);
            }
          }
        }
        if (await partial.length() != file.size) {
          await partial.delete();
          throw const ChatError('文件不完整，请重新下载');
        }
      }
      _check(key);
      final digest = file.contentHash;
      if (digest == null) return await _commit(key, file, partial, job);
      return (await _publish(
        key,
        file,
        partial,
        digest,
        job: job,
        receivedDigest: receivedDigest,
      ))!;
    } finally {
      if (await partial.exists()) {
        if (key.kind == CacheKind.thumbnail ||
            source != null ||
            await partial.length() == 0) {
          await partial.delete();
        } else {
          await File(p.join(target.parent.path, 'info.json')).writeAsString(
            jsonEncode({'mediaType': file.mediaType}),
            flush: true,
          );
        }
      }
    }
  }

  static final _hashed = RegExp(r'^[0-9a-f]{32}$');

  // Only traverse the private login / membership / attachment hierarchy.
  // The outbox, exported files and original media are outside this tree.
  Stream<Directory> _folders(Directory parent) async* {
    if (_closed || !await parent.exists()) return;
    try {
      await for (final entity in parent.list(followLinks: false)) {
        if (_closed) return;
        if (entity is Directory && _hashed.hasMatch(p.basename(entity.path))) {
          yield entity;
        }
      }
    } on PathNotFoundException {
      // The membership may have been removed by a concurrent sync.
    }
  }

  Future<CacheKind> _originalKind(File metadata) async {
    try {
      final info = jsonDecode(await metadata.readAsString());
      // Older caches stored the entire attachment under 'file'.
      if (info case {'file': {'mediaType': String type}}) return _kind(type);
      if (info case {'mediaType': String type}) return _kind(type);
    } on PathNotFoundException {
      return CacheKind.file;
    } on FormatException {
      return CacheKind.file;
    }
    return CacheKind.file;
  }

  Future<Map<CacheKind, int>> usage() async {
    final sizes = await _scan();
    final messageBytes = messages.bytes;
    if (messageBytes > 0) sizes[CacheKind.messages] = messageBytes;
    return sizes;
  }

  Future<void> clear(Set<CacheKind> kinds) async {
    if (_closed || kinds.isEmpty) return;
    if (_optimizing) throw const ChatError('正在优化缓存', 409);
    if (_clearing.isNotEmpty) throw const ChatError('正在清理缓存', 499);
    _clearing.addAll(kinds);
    try {
      // Invalidate in-memory previews too, including local original fallbacks.
      if (_clearing.contains(CacheKind.thumbnail) ||
          _clearing.contains(CacheKind.image) ||
          _clearing.contains(CacheKind.video)) {
        _mediaGeneration++;
      }
      if (_clearing.contains(CacheKind.image)) _avatarGeneration++;
      if (_clearing.remove(CacheKind.messages)) messages.clear();
      if (_clearing.isEmpty) return;
      await _cancel(kinds: _clearing);
      await _scan(remove: _clearing);
      if (_clearing.length == CacheKind.values.length - 1) {
        _index.clear();
      } else {
        _index.remove(_clearing.map((kind) => kind.name));
      }
      if (_clearing.contains(CacheKind.image)) {
        workspace.clearFiles(FileCategory.image);
      }
      if (_clearing.contains(CacheKind.video)) {
        workspace.clearFiles(FileCategory.video);
      }
      if (_clearing.contains(CacheKind.file)) {
        workspace.clearFiles(FileCategory.file);
      }
    } finally {
      _clearing.clear();
    }
  }

  bool _optimizing = false;
  Future<Map<CacheKind, int>> _scan({Set<CacheKind> remove = const {}}) async {
    final bytes = <CacheKind, int>{};
    await for (final scope in _folders(root)) {
      await for (final folder in _folders(scope)) {
        try {
          final id = p.basename(folder.path);
          final membership = p.basename(scope.path);
          final writing = _jobs.values.where(
            (job) => job.local.scope == membership && job.local.id == id,
          );
          final files = await folder
              .list(followLinks: false)
              .where((x) => x is File)
              .cast<File>()
              .toList();
          final info = files
              .where((x) => p.basename(x.path) == 'info.json')
              .firstOrNull;
          final original = membership == _avatarScope
              ? CacheKind.image
              : info == null
              ? CacheKind.file
              : await _originalKind(info);
          // Delete metadata last so a locked original retains its category.
          for (final file in [...files.where((x) => x != info), ?info]) {
            if (_closed) return bytes;
            final name = p.basename(file.path);
            final thumb = name == 'thumb' || name == 'thumb.part';
            if (!thumb &&
                file != info &&
                name != 'original' &&
                !name.startsWith('original.')) {
              continue;
            }
            if (writing.any(
              (job) => (job.local.kind == CacheKind.thumbnail) == thumb,
            )) {
              continue;
            }
            final kind = thumb ? CacheKind.thumbnail : original;
            if (remove.contains(kind)) {
              await file.delete();
            } else if (remove.isEmpty) {
              final stat = await file.stat();
              if (stat.type == FileSystemEntityType.file && stat.size > 0) {
                bytes[kind] = (bytes[kind] ?? 0) + stat.size;
              }
            }
          }
          if (remove.length == CacheKind.values.length - 1 &&
              await folder.list().isEmpty) {
            await folder.delete();
          }
        } on PathNotFoundException {
          // Already deleted or renamed during the scan.
        }
      }
    }
    return bytes;
  }

  Future<void> reconcile(Iterable<Conversation> rooms) async {
    workspace.reconcile(rooms);
    final valid = rooms.map(_scope).toSet();
    _removed.removeAll(valid);
    for (final scope
        in _jobs.values.map((j) => j.local.scope).toSet().difference(valid)) {
      _removed.add(scope);
      await _cancel(scope: scope);
    }
  }

  Future<void> remove(Conversation room) {
    workspace.hide(room.id, room.membership);
    final scope = _scope(room);
    _removed.add(scope);
    return _cancel(scope: scope);
  }

  Future<void> stopTransfers(Conversation room) => _cancel(scope: _scope(room));

  Future<void> _cancel({String? scope, Set<CacheKind>? kinds}) async {
    final jobs = [
      for (final e in _jobs.entries)
        if ((scope == null || e.value.local.scope == scope) &&
            (kinds == null || kinds.contains(e.key.kind)))
          e,
    ];
    for (final job in jobs) {
      _stopJob(job.key, job.value);
    }
    await Future.wait(
      jobs.map(
        (j) => j.value.result.future.then<void>((_) {}, onError: (Object _) {}),
      ),
    );
  }

  Future<void> close() {
    if (!_closed) downloads.dispose();
    _closed = true;
    workspace.close();
    _index.close();
    messages.close();
    return _cancel();
  }
}
