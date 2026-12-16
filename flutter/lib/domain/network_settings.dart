import 'dart:convert';
import 'dart:io';

/// Only the server URI identifies an account. A proxy changes the route,
/// never the server, credentials or cache namespace.
class NetworkSettings {
  const NetworkSettings(
    this.server, {
    this.proxy,
    this.ignoreCertificate = false,
  });

  final Uri server;
  final Uri? proxy;
  final bool ignoreCertificate;
  static const storageKey = 'trchat.network';

  static String addressOf(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return '$host${uri.path}';
  }

  factory NetworkSettings.fromFields({
    required String address,
    required String port,
    required bool https,
    String? proxyAddress,
    String? proxyPort,
    bool ignoreCertificate = false,
  }) {
    final input = address.trim();
    final slash = input.indexOf('/');
    final host = slash < 0 ? input : input.substring(0, slash);
    final path = slash < 0
        ? ''
        : input.substring(slash).replaceFirst(RegExp(r'/+$'), '');
    if (input.contains('://') || RegExp(r'[\s?#\\]').hasMatch(input)) {
      throw const FormatException('服务器地址请填写 IP 或域名，无需输入协议');
    }
    final server = Uri(
      scheme: https ? 'https' : 'http',
      host: _host(host, '服务器'),
      port: _port(port, '服务器'),
      path: path,
    );
    final proxy = proxyAddress == null
        ? null
        : Uri(
            scheme: 'http',
            host: _host(proxyAddress.trim(), '代理'),
            port: _port(proxyPort ?? '', '代理'),
          );
    return NetworkSettings(
      server,
      proxy: proxy,
      ignoreCertificate: https && ignoreCertificate,
    );
  }

  static String _host(String input, String label) {
    if (input.isEmpty) throw FormatException('请填写$label地址');
    final bracketed = input.startsWith('[') && input.endsWith(']');
    final host = bracketed ? input.substring(1, input.length - 1) : input;
    final ip = InternetAddress.tryParse(host);
    if (ip != null &&
        !host.contains('%') &&
        (!bracketed || ip.type == InternetAddressType.IPv6)) {
      return ip.address;
    }
    final name = input.endsWith('.')
        ? input.substring(0, input.length - 1)
        : input;
    final part = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9_-]{0,61}[a-zA-Z0-9])?$');
    if (name.length > 253 ||
        RegExp(r'^[0-9.]+$').hasMatch(name) ||
        !name.split('.').every(part.hasMatch)) {
      throw FormatException('$label地址请填写有效的 IP 或域名，端口请单独填写');
    }
    return input;
  }

  static int _port(String input, String label) {
    final text = input.trim();
    final port = int.tryParse(text);
    if (!RegExp(r'^\d{1,5}$').hasMatch(text) ||
        port == null ||
        port < 1 ||
        port > 65535) {
      throw FormatException('$label端口应为 1 到 65535 的整数');
    }
    return port;
  }

  String encode() => jsonEncode({
    'server': server.toString(),
    if (proxy != null) 'proxy': proxy.toString(),
    if (ignoreCertificate && server.scheme == 'https')
      'certificateExceptionOrigin': server.origin,
  });

  factory NetworkSettings.decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final server = Uri.parse(json['server'] as String);
    final proxy = json['proxy'] == null
        ? null
        : Uri.parse(json['proxy'] as String);
    if (!['http', 'https'].contains(server.scheme) ||
        server.hasQuery ||
        server.hasFragment ||
        server.userInfo.isNotEmpty ||
        (proxy != null &&
            (proxy.scheme != 'http' ||
                proxy.userInfo.isNotEmpty ||
                proxy.path.isNotEmpty ||
                proxy.hasQuery ||
                proxy.hasFragment))) {
      throw const FormatException('网络设置无效');
    }
    return NetworkSettings.fromFields(
      address: addressOf(server),
      port: '${server.port}',
      https: server.scheme == 'https',
      proxyAddress: proxy?.host,
      proxyPort: proxy?.port.toString(),
      // Older versions saved a general boolean. Only honor a new opt-in
      // scoped to this exact HTTPS endpoint, including background refresh.
      ignoreCertificate:
          server.scheme == 'https' &&
          server.host.isNotEmpty &&
          json['certificateExceptionOrigin'] == server.origin,
    );
  }
}
