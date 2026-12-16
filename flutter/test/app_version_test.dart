import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/update_schedule.dart';
import 'package:tr_chat/data/app_update.dart';
import 'package:tr_chat/features/conversations/about_page.dart';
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

  test('successful checks reset the device interval and never disables only automatic checks', () async {
    final store = MemoryStore();
    final schedule = UpdateSchedule(store);
    await schedule.load();
    expect(schedule.days, 1);
    await schedule.setDays(9);
    await schedule.recordSuccess();
    final restored = UpdateSchedule(store);
    await restored.load();
    final last = restored.checkedAt!;
    expect(
      restored.remaining(last.add(const Duration(days: 8))),
      const Duration(days: 1),
    );
    expect(
      restored.remaining(last.add(const Duration(days: 9))),
      Duration.zero,
    );
    await restored.setDays(0);
    await schedule.load();
    expect(schedule.remaining(last.add(const Duration(days: 500))), isNull);
  });

  testWidgets(
    'About saves custom days and never, with manual checks still available',
    (tester) async {
      final store = MemoryStore();
      final schedule = UpdateSchedule(store);
      await schedule.setDays(0);
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: UpdateCheck(
            schedule: schedule,
            readVersion: () async {
              attempts++;
              throw const VersionUnavailable();
            },
            child: AboutPage(schedule, readVersion: () async => '1.1.2'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(attempts, 0);
      expect(find.textContaining('版本 1.1.2'), findsOneWidget);
      expect(find.text('永不'), findsOneWidget);
      await tester.tap(find.text('检查更新'));
      await tester.pump();
      expect(find.byType(UpdateDialog), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('自动检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义天数'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '13');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('每 13 天'), findsOneWidget);
      final restored = UpdateSchedule(store);
      await restored.load();
      expect(restored.days, 13);
      await tester.tap(find.text('自动检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永不'));
      await tester.pumpAndSettle();
      expect(schedule.days, 0);
    },
  );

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
            schedule: UpdateSchedule(store),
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
