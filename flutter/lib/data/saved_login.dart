import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'device_store.dart';

typedef SavedLogin = ({String account, String password});

/// A user-selected login is independent of the session token and chat cache.
class SavedLogins {
  const SavedLogins(this._store);
  final DeviceStore _store;

  String _key(Uri server) =>
      'trchat.login.${sha256.convert(utf8.encode(server.toString()))}';

  Future<SavedLogin?> read(Uri server) async {
    final value = await _store.read(_key(server));
    if (value == null) return null;
    final data = jsonDecode(value);
    if (data case {'account': String account, 'password': String password}) {
      if (account.isNotEmpty && password.isNotEmpty) {
        return (account: account, password: password);
      }
    }
    return null;
  }

  Future<void> save(Uri server, String account, String password) =>
      _store.write(
        _key(server),
        jsonEncode({'account': account, 'password': password}),
      );

  Future<void> forget(Uri server) => _store.write(_key(server), null);
}
