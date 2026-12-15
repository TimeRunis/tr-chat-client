import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/models.dart';
import 'local_files.dart';

abstract interface class DeviceStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SecureStore implements DeviceStore {
  const SecureStore();
  static const _vault = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _vault.read(key: key);
  @override
  Future<void> write(String key, String? value) => value == null
      ? _vault.delete(key: key)
      : _vault.write(key: key, value: value);
}

/// Queues are isolated by server and account. Serialize writes to prevent
/// stale pending items from replacing later acknowledgements.
class Outbox {
  final DeviceStore store;
  final String key;
  Outbox(this.store, String deviceKey) : key = 'queue.$deviceKey';
  final items = <String, Outgoing>{};
  Future<void> _tail = Future.value();

  Future<void> restore() async {
    final raw = await store.read(key);
    if (raw == null) return;
    for (final item in (jsonDecode(raw) as List).cast<Json>().map(
      Outgoing.fromJson,
    )) {
      items[item.clientId] = item;
    }
  }

  Future<void> save() {
    final content = items.isEmpty ? null : jsonEncode(items.values.toList());
    final next = _tail.then((_) => store.write(key, content));
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> clear() {
    for (final item in items.values) {
      releaseFile(item);
    }
    items.clear();
    return save();
  }

  void releaseFile(Outgoing item) {
    LocalFiles.release(item.file?.path);
  }
}
