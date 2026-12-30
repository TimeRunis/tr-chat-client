import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/registration.dart';
import 'device_store.dart';
import 'windows_sessions.dart';

typedef SavedLogin = ({String account, String? password});

class SavedLoginAvatar {
  const SavedLoginAvatar(this.url, this.bytes);
  final String? url;
  final Uint8List? bytes;
}

/// A user-selected login is independent of the session token and chat cache.
class SavedLogins {
  const SavedLogins(this._store);
  final DeviceStore _store;

  String _key(Uri server) =>
      'trchat.login.${sha256.convert(utf8.encode(server.toString()))}';
  String _avatarKey(Uri server) =>
      'trchat.avatar.${sha256.convert(utf8.encode(server.toString()))}';

  Future<List<SavedLogin>> read(Uri server) async =>
      _decode(await _store.read(_key(server)));

  Future<Map<String, SavedLoginAvatar>> readAvatars(Uri server) async {
    final raw = await _store.read(_avatarKey(server));
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return {};
      final result = <String, SavedLoginAvatar>{};
      for (final entry in data.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final value = entry.value as Map;
        final url = value['url'];
        final encoded = value['bytes'];
        result[entry.key as String] = SavedLoginAvatar(
          url is String ? url : null,
          encoded is String ? Uint8List.fromList(base64Decode(encoded)) : null,
        );
      }
      return result;
    } on FormatException {
      return {};
    }
  }

  Future<void> saveAvatar(
    Uri server,
    String account,
    String? url,
    Uint8List? bytes,
  ) async {
    final key = _avatarKey(server);
    final raw = await _store.read(key);
    final data = <String, dynamic>{};
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) data.addAll(decoded.cast<String, dynamic>());
      } on FormatException {
        // Replace a corrupt avatar index with the new entry.
      }
    }
    final normalized = accountKey(account);
    if (url == null && bytes == null) {
      data.remove(normalized);
    } else {
      data[normalized] = {
        'url': ?url,
        // Keep the login store small if a server returns an unusually large
        // avatar. The URL remains available for future refreshes.
        if (bytes != null && bytes.length <= 256 * 1024)
          'bytes': base64Encode(bytes),
      };
    }
    await _store.write(key, data.isEmpty ? null : jsonEncode(data));
  }

  List<SavedLogin> _decode(String? value) {
    if (value == null) return [];
    final dynamic data;
    try {
      data = jsonDecode(value);
    } on FormatException {
      // A corrupted history should not prevent a new sign-in.
      return [];
    }
    // Legacy clients stored a single object under the same server key.
    final entries = data is List ? data : [data];
    final logins = <SavedLogin>[];
    for (final entry in entries) {
      if (entry case {'account': String account}) {
        final password = entry['password'];
        if (account.trim().isEmpty) continue;
        logins.add((
          account: account.trim(),
          password: password is String && password.isNotEmpty ? password : null,
        ));
      }
    }
    return logins;
  }

  Future<void> _edit(Uri server, void Function(List<SavedLogin>) change) {
    Future<void> write(DeviceStore store) async {
      final key = _key(server);
      final entries = _decode(await store.read(key));
      change(entries);
      await store.write(
        key,
        entries.isEmpty
            ? null
            : jsonEncode([
                for (final item in entries)
                  {'account': item.account, 'password': ?item.password},
              ]),
      );
    }

    return _store is WindowsStore ? _store.edit(write) : write(_store);
  }

  Future<void> save(
    Uri server,
    String account,
    String? password, {
    bool primary = true,
  }) => _edit(server, (entries) {
    final key = accountKey(account);
    entries.removeWhere((e) => accountKey(e.account) == key);
    entries.insert(primary || entries.isEmpty ? 0 : 1, (
      account: account.trim(),
      password: password,
    ));
  });

  Future<void> changePassword(Uri server, String account, String? password) =>
      _edit(server, (entries) {
        final key = accountKey(account);
        final index = entries.indexWhere((e) => accountKey(e.account) == key);
        if (index < 0 || entries[index].password == null) return;
        entries[index] = (account: entries[index].account, password: password);
      });

  Future<void> forget(Uri server, String account) async {
    await _edit(server, (entries) {
      final key = accountKey(account);
      entries.removeWhere((e) => accountKey(e.account) == key);
    });
    final raw = await _store.read(_avatarKey(server));
    if (raw == null) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return;
      data.remove(accountKey(account));
      await _store.write(
        _avatarKey(server),
        data.isEmpty ? null : jsonEncode(data),
      );
    } on FormatException {
      await _store.write(_avatarKey(server), null);
    }
  }
}
