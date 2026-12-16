import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models.dart';
import 'chat_api.dart';
import 'file_api.dart';
import 'local_thumbnail.dart';
import 'message_cache.dart';
import 'workspace_cache.dart';

enum CacheKind { image, video, file, thumbnail, messages }

typedef _Key = ({String scope, String id, CacheKind kind});

CacheKind _kind(String? mediaType) {
  if (mediaType?.startsWith('image/') == true) return CacheKind.image;
  if (mediaType?.startsWith('video/') == true) return CacheKind.video;
  return CacheKind.file;
}

class _Transfer {
  final token = CancelToken();
  final result = Completer<File>();
  final listeners = <void Function(double)>{};
  void progress(double value) {
    for (final listener in listeners) {
      listener(value);
    }
  }
}

/// Disk entries belong to one server, account and membership. The same work
/// is shared by history prefetch, the gallery, file exports and playback.
class AttachmentCache {
  AttachmentCache(this.root, FileApi files) : _files = files, localOnly = false;
  AttachmentCache.forCleanup(this.root) : _files = null, localOnly = true;
  final Directory root;
  final FileApi? _files;
  late final messages = MessageCache(root);
  late final workspace = WorkspaceCache(root);
  bool localOnly;
  static const uncached = ChatError('文件尚未缓存，连接服务器后可查看', 409);
  static const unavailable = ChatError('私聊已结束，此文件未缓存到本机', 409);
  static const invalid = ChatError('附件已失效，本机没有完整缓存', 410, null, 'FILE_INVALID');
  final _avatars = <String, Future<Uint8List>>{};
  static final _avatarScope = _hash('avatars');
  int _avatarGeneration = 0;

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
  final _waiting = Queue<_Key>();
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
  _Key _key(Conversation room, Attachment file, bool thumb) => (
    scope: _scope(room),
    id: _hash(file.id),
    kind: thumb ? CacheKind.thumbnail : _kind(file.mediaType),
  );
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
    final key = _key(room, file, thumb);
    _check(key);
    final target = _target(key, file);
    final stat = await target.stat();
    _check(key);
    if (stat.type != FileSystemEntityType.file ||
        stat.size < 1 ||
        (thumb ? stat.size > 8 * 1024 * 1024 : stat.size != file.size)) {
      return null;
    }
    return target;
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
  }) async {
    // A cached original should never wait behind a network download.
    final cached = await lookup(room, file);
    if (cached != null) return cached;
    if (file.isInvalid) throw invalid;
    if (room.readOnly) throw unavailable;
    if (localOnly) throw uncached;
    return _get(room, file, progress: progress);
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

  final _starts = <_Key, Future<void> Function()>{};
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
    _check(key);
    final job = _jobs.putIfAbsent(key, () {
      final next = _Transfer();
      Future<void> run() async {
        try {
          final target = await lookup(room, file, thumb: thumb);
          final value =
              target ?? await _write(room, file, key, next, source, preview);
          _check(key);
          next.result.complete(value);
        } catch (e, s) {
          next.result.completeError(e, s);
        } finally {
          _jobs.remove(key);
        }
      }

      if (thumb) {
        // FileApi already limits network thumbnail traffic to two requests.
        unawaited(run());
      } else {
        _starts[key] = run;
        _waiting.addLast(key);
      }
      return next;
    });
    if (progress != null) job.listeners.add(progress);
    if (!thumb) {
      if (!background && _waiting.remove(key)) _waiting.addFirst(key);
      _pump();
    }
    try {
      return await job.result.future;
    } finally {
      if (progress != null) job.listeners.remove(progress);
    }
  }

  void _pump() {
    // Leave server capacity for two thumbnails and an interactive stream.
    if (_running != 0 || _waiting.isEmpty) return;
    final run = _starts.remove(_waiting.removeFirst())!;
    _running++;
    run().whenComplete(() {
      _running--;
      _pump();
    });
  }

  Future<File> _write(
    Conversation room,
    Attachment file,
    _Key key,
    _Transfer job,
    File? source,
    Uint8List? preview,
  ) async {
    final target = _target(key, file);
    final partial = File('${target.path}.part');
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
          final local =
              await lookup(room, file) ??
              await _get(room, file, background: true);
          _check(key);
          bytes = await localThumbnail(local, video: file.video);
        }
        if (bytes == null || bytes.isEmpty) throw const ChatError('无缩略图', 404);
        _check(key);
        await partial.writeAsBytes(bytes, flush: true);
      } else {
        if (source != null && (await source.stat()).size == file.size) {
          await source.copy(partial.path);
        } else {
          for (var attempt = 0; ; attempt++) {
            _check(key);
            if (localOnly) throw uncached;
            try {
              await _files!.download(file, partial, job.token, job.progress);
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
        _check(key);
        await File(
          p.join(target.parent.path, 'info.json'),
        ).writeAsString(jsonEncode({'mediaType': file.mediaType}), flush: true);
      }
      _check(key);
      return await partial.rename(target.path);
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
    if (_clearing.isNotEmpty) throw const ChatError('正在清理缓存', 499);
    _clearing.addAll(kinds);
    try {
      if (_clearing.contains(CacheKind.image)) _avatarGeneration++;
      if (_clearing.remove(CacheKind.messages)) messages.clear();
      if (_clearing.isEmpty) return;
      await _cancel(kinds: _clearing);
      await _scan(remove: _clearing);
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

  Future<Map<CacheKind, int>> _scan({Set<CacheKind> remove = const {}}) async {
    final bytes = <CacheKind, int>{};
    await for (final scope in _folders(root)) {
      await for (final folder in _folders(scope)) {
        try {
          final id = p.basename(folder.path);
          final membership = p.basename(scope.path);
          final writing = _jobs.keys.where(
            (key) => key.scope == membership && key.id == id,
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
              (key) => (key.kind == CacheKind.thumbnail) == thumb,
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
        in _jobs.keys.map((k) => k.scope).toSet().difference(valid)) {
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
    bool matches(_Key key) =>
        (scope == null || key.scope == scope) &&
        (kinds == null || kinds.contains(key.kind));
    for (final key in _waiting.toList()) {
      if (!matches(key)) continue;
      _waiting.remove(key);
      _starts.remove(key);
      _jobs.remove(key)?.result.completeError(const ChatError('传输已取消', 499));
    }
    final jobs = [
      for (final e in _jobs.entries)
        if (matches(e.key)) e.value,
    ];
    for (final job in jobs) {
      job.token.cancel();
    }
    await Future.wait(
      jobs.map(
        (j) => j.result.future.then<void>((_) {}, onError: (Object _) {}),
      ),
    );
  }

  Future<void> close() {
    _closed = true;
    workspace.close();
    messages.close();
    return _cancel();
  }
}
