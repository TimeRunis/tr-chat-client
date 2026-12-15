import 'dart:io';

import 'chat_api.dart';

Uri storageUri(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const ChatError('无效的临时存储地址', 400);
  }
  return uri;
}

/// Use the configured route and certificate policy for one API instance only.
/// Certificate exceptions apply only to this HTTPS origin. Never change the
/// process-wide certificate policy or silently bypass a selected proxy.
HttpClient networkClient(
  Uri server, {
  Uri? proxy,
  bool ignoreCertificate = false,
}) {
  final route = proxy == null
      ? 'DIRECT'
      : 'PROXY ${proxy.host.contains(':') ? '[${proxy.host}]' : proxy.host}:${proxy.port}';
  final client = HttpClient();
  client.findProxy = (_) => route;
  client.badCertificateCallback = (certificate, host, port) =>
      ignoreCertificate &&
      server.scheme == 'https' &&
      host == server.host &&
      port == server.port;
  return client;
}
