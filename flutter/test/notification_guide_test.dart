import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/domain/alerts.dart';
import 'package:tr_chat/features/conversations/notification_guide.dart';

void main() {
  const system = MethodChannel('tr_chat/notification_settings');
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Map<String, bool?> status;
  setUp(() {
    calls.clear();
    status = {'channels': true, 'exists': true, 'allowed': true};
    messenger.setMockMethodCallHandler(system, (call) async {
      calls.add(call);
      return call.method == 'status' ? status : true;
    });
    messenger.setMockMethodCallHandler(plugin, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(system, null);
    messenger.setMockMethodCallHandler(plugin, null);
  });

  Future<void> show(WidgetTester tester, AlertMode mode) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationGuide(mode: mode, background: true, hasSources: true),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'channel visibility needs separate confirmation and refreshes on resume',
    (tester) async {
      status['dnd'] = true;
      await show(tester, AlertMode.system);
      expect(find.textContaining('请单独检查'), findsOneWidget);
      expect(find.textContaining('可能拦截'), findsOneWidget);
      await tester.tap(find.text('聊天消息 · 锁屏显示'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments, {'page': 'channel', 'id': 'messages'});
      expect(
        calls.where((c) => c.method == 'createNotificationChannel'),
        isEmpty,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      status.addAll({'dnd': false, 'hidden': true, 'restricted': true});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('已隐藏锁屏通知'), findsOneWidget);
      expect(find.textContaining('未开启勿扰'), findsOneWidget);
      expect(find.textContaining('限制了后台运行'), findsOneWidget);
    },
  );

  testWidgets(
    'opens the silent channel before the first message without notifying',
    (tester) async {
      status['exists'] = false;
      await show(tester, AlertMode.silent);
      expect(calls.single.arguments, 'quiet');
      await tester.tap(find.text('静默消息 · 锁屏显示'));
      await tester.pumpAndSettle();
      expect(calls.map((c) => c.method), [
        'status',
        'createNotificationChannel',
        'open',
      ]);
      expect(calls[1].arguments['id'], 'quiet');
      expect(calls[1].arguments['playSound'], isFalse);
      expect(calls.last.arguments, {'page': 'channel', 'id': 'quiet'});
    },
  );

  testWidgets(
    'legacy Android links to app settings and gives manual fallback',
    (tester) async {
      status.addAll({'channels': false, 'allowed': false});
      messenger.setMockMethodCallHandler(system, (call) async {
        calls.add(call);
        return call.method == 'status' ? status : false;
      });
      await show(tester, AlertMode.inApp);
      expect(find.textContaining('系统已关闭通知'), findsOneWidget);
      expect(find.textContaining('· 锁屏显示'), findsNothing);
      await tester.tap(find.text('应用通知'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['page'], 'app');
      expect(find.textContaining('无法直接打开'), findsOneWidget);
    },
  );
}
