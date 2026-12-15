import 'dart:convert';
import 'dart:io';

import '../domain/models.dart';
import 'attachment_cache.dart';
import 'chat_api.dart';
import 'device_store.dart';

class CachedAccount {
  const CachedAccount(this.server, this.id, this.name, this.key);
  final String server, id, name, key;
  String get label => '$name · $id';
  factory CachedAccount.fromJson(Json j) =>
      CachedAccount(j['server'], j['id'], j['name'], j['key']);
  Json toJson() => {'server': server, 'id': id, 'name': name, 'key': key};
}

/// The account directory is independent of the current login credential.
/// Other accounts only expose aggregate disk usage and explicit cleanup.
class AccountCaches {
  AccountCaches(this._store, this._directory);
  static const _key = 'trchat.cache.accounts';
  final DeviceStore _store;
  final Future<Directory?> Function(String key) _directory;
  List<CachedAccount> accounts = const [];
  CachedAccount? current;
  AttachmentCache? _active;

  Future<void> load() async {
    final raw = await _store.read(_key);
    accounts = raw == null
        ? []
        : (jsonDecode(raw) as List)
              .cast<Json>()
              .map(CachedAccount.fromJson)
              .toList();
  }

  Future<CachedAccount> register(
    String server,
    Person user, {
    String? legacyKey,
  }) async {
    final existing = accounts
        .where((a) => a.server == server && a.id == user.id)
        .firstOrNull;
    final entry = CachedAccount(
      server,
      user.id,
      user.name,
      legacyKey ?? existing?.key ?? ChatApi.newId(),
    );
    final next = [entry, ...accounts.where((a) => a != existing)];
    if (existing == null ||
        existing.name != entry.name ||
        existing.key != entry.key) {
      await _store.write(_key, jsonEncode(next));
    }
    accounts = next;
    return entry;
  }

  void bind(CachedAccount account, AttachmentCache? active) {
    current = account;
    _active = active;
  }

  void detach() {
    current = null;
    _active = null;
  }

  Future<void> updateName(Person user) async {
    final old = current;
    if (old == null || old.id != user.id || old.name == user.name) return;
    final replacement = CachedAccount(old.server, old.id, user.name, old.key);
    current = replacement;
    accounts = [for (final a in accounts) a == old ? replacement : a];
    await _store.write(_key, jsonEncode(accounts));
  }

  Future<void> _visit(
    CachedAccount? scope,
    Future<void> Function(AttachmentCache) run,
  ) async {
    for (final account in accounts) {
      if (scope != null && scope.key != account.key) continue;
      final active = account.key == current?.key ? _active : null;
      if (active != null) {
        await run(active);
        continue;
      }
      final root = await _directory(account.key);
      if (root == null || !await root.exists()) continue;
      final cache = AttachmentCache.forCleanup(root);
      try {
        await run(cache);
      } finally {
        await cache.close();
      }
    }
  }

  Future<Map<CacheKind, int>> usage(CachedAccount? scope) async {
    final result = <CacheKind, int>{};
    await _visit(scope, (cache) async {
      for (final entry in (await cache.usage()).entries) {
        result[entry.key] = (result[entry.key] ?? 0) + entry.value;
      }
    });
    return result;
  }

  Future<void> clear(CachedAccount? scope, Set<CacheKind> kinds) =>
      _visit(scope, (cache) => cache.clear(kinds));
}
