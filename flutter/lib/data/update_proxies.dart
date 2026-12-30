import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/network_settings.dart';
import 'chat_api.dart';
import 'device_store.dart';

enum UpdateProxyMode { automatic, manual, disabled }

typedef UpdateProxyChoice = ({UpdateProxyMode mode, Uri? site});

/// Release mirrors are published by one chat server. They are independent of
/// the HTTP proxy used to connect to that server and to GitHub.
class UpdateProxies {
  const UpdateProxies(this.store, this.network);
  final DeviceStore store;
  final NetworkSettings network;

  String get _key =>
      'update.proxy.${sha256.convert(utf8.encode(network.server.toString()))}';

  Future<UpdateProxyChoice> read() async {
    final value = await store.read(_key);
    if (value == 'off') return (mode: UpdateProxyMode.disabled, site: null);
    final site = _prefix(value);
    return site == null
        ? (mode: UpdateProxyMode.automatic, site: null)
        : (mode: UpdateProxyMode.manual, site: site);
  }

  Future<void> save(UpdateProxyChoice choice) =>
      store.write(_key, switch (choice.mode) {
        UpdateProxyMode.automatic => null,
        UpdateProxyMode.disabled => 'off',
        UpdateProxyMode.manual => choice.site!.toString(),
      });

  static Uri? _prefix(String? raw) {
    if (raw == null || raw.contains(RegExp(r'[\s\\]'))) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535) {
      return null;
    }
    return uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
  }

  Future<List<Uri>> sites() async {
    final api = ChatApi(
      network.server,
      null,
      network.proxy,
      network.ignoreCertificate,
    );
    try {
      final entries = await api.githubProxies();
      return entries.map(_prefix).whereType<Uri>().toSet().toList();
    } finally {
      api.close();
    }
  }

  Future<List<Uri>> resolve() async {
    try {
      final choice = await read();
      if (choice.mode == UpdateProxyMode.disabled) return const [];
      final available = await sites();
      if (choice.mode == UpdateProxyMode.automatic) return available;
      return [if (available.contains(choice.site)) choice.site!];
    } on Exception {
      // A missing endpoint or an unavailable server must not block updates.
      return const [];
    }
  }
}
