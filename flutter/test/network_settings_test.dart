import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/domain/network_settings.dart';
import 'package:tr_chat/features/login/server_settings_page.dart';
import 'package:tr_chat/ui/theme.dart';

import 'support/fixtures.dart';

void main() {
  test('legacy certificate bypass is discarded while server and proxy survive', () {
    final settings = NetworkSettings.decode(
      '{"server":"https://chat.example.org:443/path","ignoreCertificate":true,'
      '"proxy":"http://localhost:7890"}',
    );
    expect(settings.ignoreCertificate, isFalse);
    expect(settings.server.path, '/path');
    expect(settings.proxy?.port, 7890);
    expect(settings.encode(), isNot(contains('ignoreCertificate')));
    expect(
      NetworkSettings.decode(
        '{"server":"https://chat.example.org:8443","certificateExceptionOrigin":"https://chat.example.org"}',
      ).ignoreCertificate,
      isFalse,
    );
  });

  testWidgets(
    'only ten recent HTTPS taps expose a persistent explicit exception',
    (tester) async {
      final store = MemoryStore();
      store.values[NetworkSettings.storageKey] =
          '{"server":"https://chat.example.org","ignoreCertificate":true}';
      final session = SessionController(store);
      addTearDown(session.dispose);
      await session.restore();
      expect(session.network.ignoreCertificate, isFalse);
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          theme: const Palette(false).theme,
          home: const Scaffold(),
        ),
      );
      Future<void> open() async {
        key.currentState!.push(
          MaterialPageRoute<bool>(builder: (_) => ServerSettingsPage(session)),
        );
        await tester.pumpAndSettle();
      }

      Future<void> taps(int count) async {
        for (var i = 0; i < count; i++) {
          await tester.tap(find.text('HTTPS'));
          await tester.pump(const Duration(milliseconds: 90));
        }
      }

      final option = find.text('忽略 HTTPS 证书验证');
      await open();
      expect(option, findsNothing);
      await taps(9);
      expect(option, findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await taps(1);
      expect(option, findsNothing);
      await tester.tap(find.text('HTTP'));
      await tester.pump();
      await taps(9);
      expect(option, findsNothing);
      await taps(1);
      expect(option, findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
        isFalse,
      );
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(session.network.ignoreCertificate, isTrue);
      expect(
        NetworkSettings.decode(store.values[NetworkSettings.storageKey]!)
            .ignoreCertificate,
        isTrue,
      );
      await open();
      expect(option, findsNothing);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(session.network.ignoreCertificate, isFalse);
      expect(
        NetworkSettings.decode(store.values[NetworkSettings.storageKey]!)
            .ignoreCertificate,
        isFalse,
      );
    },
  );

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
