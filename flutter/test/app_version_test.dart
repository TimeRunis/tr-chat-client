import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/app_update.dart';
import 'package:tr_chat/features/update_dialog.dart';

import 'support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tr_chat/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<String> ios(String? compiled) =>
      readInstalledVersion(platform: 'ios', buildName: compiled);

  test(
    'iOS prefers the app bundle even if Flutter has a stale version',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'installedVersion');
        return '1.10.0';
      });
      expect(await ios('0.1.0'), '1.10.0');
      expect(await ios(null), '1.10.0');
      expect(
        await readInstalledVersion(platform: 'windows', buildName: '2.0.1'),
        '2.0.1',
      );
    },
  );

  test(
    'missing or unusable iOS versions fall back to a valid Flutter version',
    () async {
      expect(await ios('1.2.3'), '1.2.3');
      for (final value in [
        null,
        '',
        '   ',
        r'$(FLUTTER_BUILD_NAME)',
        '1.x.3',
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => value);
        expect(await ios('1.2.3'), '1.2.3');
        await expectLater(ios(null), throwsA(isA<VersionUnavailable>()));
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'version'),
      );
      expect(await ios('1.2.3'), '1.2.3');
      await expectLater(ios('broken'), throwsA(isA<VersionUnavailable>()));
    },
  );

  testWidgets('a stalled native read does not block update checks', (
    tester,
  ) async {
    final pending = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (_) => pending.future);
    final result = ios('1.2.3');
    await tester.pump(const Duration(seconds: 2));
    expect(await result, '1.2.3');
    pending.complete('0.1.0');
  });

  test('a build suffix alone never prompts for a release', () {
    AppUpdate? check(String tag, {String current = '1.2.3'}) =>
        AppUpdate.parse({'tag_name': tag}, platform: 'ios', current: current);
    for (final tag in ['v1.2.2+100', '1.2.3', 'v1.2.3+4', 'v1.2.4-beta.1+5']) {
      expect(check(tag), isNull, reason: tag);
    }
    expect(check('v1.2.3+5', current: '1.2.3+4'), isNull);
    expect(check('v1.2.3', current: '1.2.3-beta.1'), isNotNull);
    final newer = check('v1.2.4+1')!;
    expect(newer.current, '1.2.3');
    expect(newer.page.toString(), '$releases/tag/v1.2.4+1');
    expect(newer.installer, isNull);
  });

  testWidgets(
    'unknown version skips startup prompts and explains manual failures',
    (tester) async {
      final store = MemoryStore();
      var attempts = 0;
      Future<String> missing() {
        attempts++;
        return ios(null);
      }

      await tester.pumpWidget(
        MaterialApp(
          home: UpdateCheck(
            store: store,
            readVersion: missing,
            child: const Text('聊天'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(find.byType(UpdateDialog), findsNothing);
      expect(store.values.containsKey('update.checked'), isFalse);

      await tester.pumpWidget(
        MaterialApp(home: UpdateDialog(null, null, readVersion: missing)),
      );
      await tester.pumpAndSettle();
      expect(find.text('无法读取当前版本，暂时无法检查更新。'), findsOneWidget);
      expect(find.textContaining('0.1.0'), findsNothing);
      expect(find.text('暂未发现新版本'), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(attempts, 3);
    },
  );
}
