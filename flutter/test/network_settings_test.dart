import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/domain/network_settings.dart';

void main() {
  test(
    'certificate exceptions default off and survive settings round trip',
    () {
      final settings = NetworkSettings.fromFields(
        address: 'chat.example.org/tr-chat/',
        port: '443',
        https: true,
        proxyAddress: '127.0.0.1',
        proxyPort: '7890',
        ignoreCertificate: true,
      );

      final restored = NetworkSettings.decode(settings.encode());
      expect(restored.server.scheme, 'https');
      expect(restored.server.path, '/tr-chat');
      expect(restored.proxy?.host, '127.0.0.1');
      expect(restored.proxy?.port, 7890);
      expect(restored.ignoreCertificate, isTrue);
    },
  );

  test('old settings remain certificate-strict', () {
    final settings = NetworkSettings.decode(
      '{"server":"https://chat.example.org:443/tr-chat"}',
    );
    expect(settings.ignoreCertificate, isFalse);
    expect(settings.proxy, isNull);
  });

  test('HTTP never stores an HTTPS certificate exception', () {
    final settings = NetworkSettings.fromFields(
      address: '192.168.1.20',
      port: '8080',
      https: false,
      ignoreCertificate: true,
    );
    expect(settings.server.scheme, 'http');
    expect(settings.ignoreCertificate, isFalse);
  });

  test('server and proxy ports are validated separately', () {
    expect(
      () => NetworkSettings.fromFields(
        address: 'chat.example.org',
        port: '443x',
        https: true,
      ),
      throwsFormatException,
    );
    expect(
      () => NetworkSettings.fromFields(
        address: 'chat.example.org',
        port: '443',
        https: true,
        proxyAddress: '127.0.0.1',
        proxyPort: '0',
      ),
      throwsFormatException,
    );
  });
}
