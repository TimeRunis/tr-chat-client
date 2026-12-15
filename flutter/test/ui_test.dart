import 'dart:io';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:tr_chat/application/windows_file_drop.dart';
import 'package:tr_chat/ui/file_drop_overlay.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/live_connection.dart' as live;
import 'package:tr_chat/ui/controls.dart';
import 'package:tr_chat/ui/chat_colors.dart';
import 'package:tr_chat/application/appearance.dart';
import 'package:tr_chat/ui/window_frame.dart';
import 'package:tr_chat/ui/conversation_transition.dart';
import 'package:tr_chat/features/chat/chat_view.dart';
import 'package:tr_chat/features/chat/image_gallery.dart';
import 'package:tr_chat/features/groups/group_files.dart';
import 'package:tr_chat/ui/file_card.dart';
import 'package:tr_chat/features/chat/mentions.dart';
import 'package:tr_chat/features/chat/chat_avatar.dart';
import 'package:tr_chat/features/chat/people.dart';
import 'package:tr_chat/ui/media_bubble.dart';
import 'package:tr_chat/features/conversations/workspace.dart';
import 'package:tr_chat/main.dart';
import 'package:tr_chat/ui/theme.dart';

import 'support/fixtures.dart';

class _OfflineApi extends PreviewApi {
  @override
  Future<Person> identity() async => throw const ChatError('offline');
}

Future<ChatController> workspace(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final api = PreviewApi()..populate();
  final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'test'));
  await repo.refresh();
  final chat = ChatController(repo, () {});
  addTearDown(chat.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: const Palette(false).theme,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      home: Workspace(chat, logout: () {}, onTheme: (_) {}),
    ),
  );
  await tester.pumpAndSettle();
  return chat;
}

void main() {
  testWidgets(
    'competing edit preserves work and blocks overwrite until reloaded',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final m = t.messages.lastWhere((m) => m.sender == me.id);
      await tester.longPress(find.text(m.text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '这边的修改');
      final updated = (chat.repo.api as PreviewApi).updateMessage(
        t.room,
        m.id,
        text: '另外一台设备的文本',
      );
      chat.live.onEvent('message.edited', {
        'membershipId': t.room.membership,
        'message': updated.toJson(),
      });
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '这边的修改');
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('载入最新内容'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, updated.text);
      final recalled = (chat.repo.api as PreviewApi).updateMessage(
        t.room,
        m.id,
      );
      chat.live.onEvent('message.recalled', {
        'membershipId': t.room.membership,
        'message': recalled.toJson(),
      });
      await tester.pumpAndSettle();
      expect(find.text('这条消息已撤回'), findsOneWidget);
      expect(find.text(updated.text), findsNothing);
      expect(field, findsNothing);
      chat.stop();
    },
  );

  testWidgets(
    'recalled attachment disappears from an open group file list and chat',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final api = chat.repo.api as PreviewApi;
      const file = Attachment('f', 'notes.txt', 3, 'text/plain');
      final m = Message(
        '8',
        '1',
        me.id,
        'c8',
        '',
        DateTime.now(),
        8,
        file: file,
      );
      api.messages['1']!.add(m);
      api.rows.first.addAll({'latestSeq': '8', 'lastMessage': m.toJson()});
      chat.live.onEvent('message.created', {
        'membershipId': t.room.membership,
        'message': m.toJson(),
      });
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(FileCard));
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      await tester.tap(find.text('撤回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(FileCard), findsOneWidget);
      final nav = Navigator.of(
        tester.element(find.byType(ChatView)),
        rootNavigator: true,
      );
      nav.push(MaterialPageRoute<void>(builder: (_) => GroupFiles(chat, t)));
      await tester.pumpAndSettle();
      expect(find.text('notes.txt'), findsOneWidget);
      final recalled = api.updateMessage(t.room, m.id);
      chat.live.onEvent('message.recalled', {
        'membershipId': t.room.membership,
        'message': recalled.toJson(),
      });
      await tester.pumpAndSettle();
      expect(find.text('notes.txt'), findsNothing);
      expect(find.text('暂无附件'), findsOneWidget);
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.byType(FileCard), findsNothing);
      expect(find.text('你撤回了一条消息'), findsOneWidget);
      chat.stop();
    },
  );

  testWidgets('recalled photos leave open preview and thumbnail strip', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 820));
    final t = chat.repo.rooms['1']!;
    final nav = Navigator.of(tester.element(find.byType(Workspace)));
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => ImageGallery(
          chat,
          t,
          [
            for (final id in ['1-1', '1-2', '1-3'])
              (messageId: id, file: Attachment(id, '$id.jpg', 3, 'image/jpeg')),
          ],
          initialIndex: 1,
          fromFiles: true,
          showGrid: (_) {},
        ),
      ),
    );
    // Revoke while the image is still loading.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('2 / 3'), findsOneWidget);
    for (final id in ['1-1', '1-2', '1-3']) {
      final recalled = (chat.repo.api as PreviewApi).updateMessage(t.room, id);
      chat.live.onEvent('message.recalled', {
        'membershipId': t.room.membership,
        'message': recalled.toJson(),
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      if (id == '1-1') expect(find.text('1 / 2'), findsOneWidget);
    }
    expect(find.text('消息已撤回'), findsOneWidget);
    expect(find.byTooltip('另存为'), findsNothing);
    chat.stop();
  });
  testWidgets(
    'long press edits the original bubble, preserves draft and confirms recall',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留草稿');
      await tester.pumpAndSettle();
      final t = chat.active!;
      final original = t.messages[t.messages.length - 2];
      await tester.longPress(find.text(original.text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(editor, '改到四点见');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('改到四点见'), findsOneWidget);
      expect(find.text('已编辑'), findsOneWidget);
      expect(t.draft, '保留草稿');
      expect(
        t.messages.singleWhere((m) => m.id == original.id).seq,
        original.seq,
      );
      await tester.longPress(find.text('改到四点见'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('撤回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认撤回'));
      await tester.pumpAndSettle();
      expect(find.text('你撤回了一条消息'), findsOneWidget);
      expect(find.text('已编辑'), findsNothing);
      expect(find.text('改到四点见'), findsNothing);
      expect(t.draft, '保留草稿');
      chat.stop();
    },
  );

  testWidgets(
    'group owner right clicks member text and can recall but not edit',
    (tester) async {
      final chat = await workspace(tester, const Size(1040, 800));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final bubble = find.descendant(
        of: find.byType(ChatView),
        matching: find.text('那就三点见！'),
      );
      await tester.tap(
        bubble,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      await tester.tap(find.text('撤回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认撤回'));
      await tester.pumpAndSettle();
      expect(find.text('你撤回了林夏的消息'), findsOneWidget);
      expect(find.text('[消息已撤回]'), findsOneWidget);
      expect(find.text('那就三点见！'), findsNothing);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('both sides have bubbles and custom colors persist per account', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.byTooltip('账号与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义外观'));
    await tester.pumpAndSettle();
    expect(find.byType(TextBubble), findsNWidgets(2));
    await tester.tap(find.text('对方气泡'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump();
    await tester.tap(find.text('应用颜色'));
    await tester.pumpAndSettle();
    expect(find.text('#123456'), findsOneWidget);
    await tester.tap(find.text('深色配色'));
    await tester.pumpAndSettle();
    expect(find.text('#123456'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    final bubbles = tester.widgetList<TextBubble>(find.byType(TextBubble));
    expect(bubbles.any((w) => w.mine), isTrue);
    expect(bubbles.any((w) => !w.mine), isTrue);
    final ctx = tester.element(find.byType(TextBubble).first);
    expect(ctx.chatColor(ChatColor.other), const Color(0xff123456));
    expect(readableOn(ctx.chatColor(ChatColor.other)), Colors.white);
    final saved = Appearance(chat.repo.outbox);
    await saved.restore();
    expect(saved.colors['light.other'], 0xff123456);
    final other = Appearance(Outbox(chat.repo.outbox.store, 'second'));
    await other.restore();
    expect(other.colors, isEmpty);
  });
  testWidgets('window caption controls call their respective actions', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => WindowFrame(
          maximized: false,
          onToggle: () => actions.add('toggle'),
          onMinimize: () => actions.add('minimize'),
          onClose: () => actions.add('close'),
          child: child!,
        ),
        home: const Scaffold(body: Text('content')),
      ),
    );
    for (final label in ['最小化', '最大化', '关闭窗口']) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
    }
    expect(actions, ['minimize', 'toggle', 'close']);
  });

  testWidgets('caption tooltips can cross into the conversation area', (
    tester,
  ) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    for (final label in ['最小化', '最大化', '还原', '关闭窗口']) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(
            maximized: label == '还原',
            onToggle: () {},
            onMinimize: () {},
            onClose: () {},
            child: child!,
          ),
          home: const Scaffold(body: Text('content')),
        ),
      );
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(find.byTooltip(label)));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      final tip = find.text(label, findRichText: true);
      expect(tip, findsOneWidget);
      final rect = tester.getRect(tip);
      final layer = tester.getRect(
        find.ancestor(of: tip, matching: find.byType(Overlay)).first,
      );
      expect(
        rect.top,
        greaterThanOrEqualTo(tester.getTopLeft(find.byType(Scaffold)).dy),
      );
      expect(layer.contains(rect.bottomRight), isTrue);
      await mouse.moveTo(const Offset(10, 220));
      await tester.pumpAndSettle();
    }
  });

  for (final width in [390.0, 1000.0]) {
    testWidgets(
      'real conversation opens inside the card over 500 ms at width $width',
      (tester) async {
        final chat = await workspace(tester, Size(width, 820));
        final row = find.text('设计小组');
        final start = tester.getTopLeft(row);
        await tester.tap(row);
        await tester.pump();
        final page = find.byType(ChatView);
        final frame = find
            .descendant(
              of: find.byType(ConversationReveal),
              matching: find.byType(ClipRRect),
            )
            .first;
        expect(tester.getRect(frame).contains(start), isTrue);
        final state = tester.state(page);
        final initialWidth = tester.getSize(page).width;
        await tester.pump(const Duration(milliseconds: 150));
        final first = tester.getRect(frame);
        expect(first.top, lessThan(start.dy));
        expect(first.height, lessThan(820));
        final bubble = find
            .descendant(of: page, matching: find.byType(TextBubble))
            .first;
        expect(first.contains(tester.getCenter(bubble)), isTrue);
        expect(first.contains(tester.getCenter(find.text('输入消息…'))), isTrue);
        expect(
          find.descendant(
            of: find.byType(ConversationReveal),
            matching: find.byWidgetPredicate(
              (w) => w is Text && w.data == '那就三点见！',
            ),
          ),
          findsNothing,
        );
        expect(tester.getSize(page).width, initialWidth);
        await tester.pump(const Duration(milliseconds: 150));
        final middle = tester.getRect(frame);
        await tester.pump(const Duration(milliseconds: 150));
        final late = tester.getRect(frame);
        expect(
          middle.height - first.height,
          greaterThan(late.height - middle.height),
        );
        expect(late.height, lessThan(820));
        expect(
          tester
              .widget<ConversationReveal>(find.byType(ConversationReveal))
              .progress,
          closeTo(.9, .001),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.getRect(frame), tester.getRect(page));
        expect(
          tester
              .widget<ConversationReveal>(find.byType(ConversationReveal))
              .progress,
          1,
        );
        await tester.pumpAndSettle();
        expect(tester.state(page), same(state));
        expect(chat.active!.room.title, '设计小组');
        expect(tester.getSize(page).width, initialWidth);
      },
    );
    testWidgets('reduced motion opens the entire chat at width $width', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await workspace(tester, Size(width, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pump();
      await tester.pump();
      final reveal = find.byType(ConversationReveal);
      expect(tester.widget<ConversationReveal>(reveal).origin, isNull);
      expect(tester.getRect(find.byType(ChatView)), tester.getRect(reveal));
      expect(find.byType(TextBubble), findsWidgets);
    });
  }

  testWidgets('switching rooms during expansion only opens the last chat', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(1000, 820));
    await tester.tap(find.text('林夏'));
    await tester.pump();
    final previous = chat.active!;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.text('设计小组'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<ChatView>(find.byType(ChatView)).timeline,
      chat.active,
    );
    expect(chat.active!.room.title, '设计小组');
    expect(
      tester
          .widget<ConversationReveal>(find.byType(ConversationReveal))
          .progress,
      closeTo(.8, .001),
    );
    await tester.pumpAndSettle();
    expect(previous.room.unread, 1);
    expect(find.text('那就三点见！'), findsNWidgets(2));
  });

  testWidgets('the opened card returns to its row without a second preview', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 820));
    await tester.tap(find.text('沈安'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(
      tester
          .widget<ConversationReveal>(find.byType(ConversationReveal))
          .progress,
      closeTo(.5, .01),
    );
    await tester.pumpAndSettle();
    expect(chat.active, isNull);
    expect(find.text('照片挑好了，谢谢你'), findsOneWidget);
  });

  testWidgets(
    'private and group avatars share presence and drop it on disconnect',
    (tester) async {
      final chat = await workspace(tester, const Size(1050, 860));
      final api = chat.repo.api as PreviewApi;
      chat.live.state = live.ConnectionState.online;
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      final avatars = find.byWidgetPredicate(
        (w) => w is ChatAvatar && w.userId == '2',
      );
      final dots = find.descendant(
        of: avatars,
        matching: find.byType(PresenceDot),
      );
      void check(bool online) {
        expect(dots, findsWidgets);
        expect(
          tester
              .widgetList<PresenceDot>(dots)
              .every((dot) => dot.online == online),
          isTrue,
        );
      }

      check(true);
      expect(
        chat.repo.rooms['2']!.room.header['peer'].containsKey('online'),
        isFalse,
      );
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(dots.evaluate().length, greaterThan(1));
      check(true);
      api.roster[1] = const Person('2', '林夏', 'admin', null, true);
      final inFlight = chat.roster(chat.active!);
      chat.live.onEvent('presence.changed', {'userId': '2', 'online': false});
      await inFlight;
      await tester.pumpAndSettle();
      check(false);
      chat.live.onEvent('presence.changed', {'userId': '2', 'online': true});
      await tester.pump();
      check(true);
      chat.live.pause();
      await tester.pump();
      check(false);
      chat.live.state = live.ConnectionState.online;
      chat.live.onEvent('session.ready', {});
      await tester.pump(const Duration(milliseconds: 190));
      await tester.pumpAndSettle();
      check(true);
    },
  );

  testWidgets('search by group ID, apply only once and enter an open group', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(360, 740));
    final api = chat.repo.api as PreviewApi;
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('新建会话'));
    await tester.pumpAndSettle();
    await tap('加入群聊');
    final field = find.widgetWithText(TextField, '输入群 ID');
    await tester.enterText(field, '101');
    await tap('查找群聊');
    expect(find.text('城市漫步'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '申请留言（选填）'),
      '  周末有空  ',
    );
    await tap('申请加入');
    expect(api.joinRecords.single['message'], '周末有空');
    expect(find.text('申请加入'), findsNothing);
    expect(chat.repo.rooms.containsKey('101'), isFalse);
    await tester.enterText(field, '10');
    await tester.enterText(field, '101');
    await tap('查找群聊');
    expect(find.text('已提交入群申请，等待管理员审批'), findsOneWidget);
    expect(api.joins, hasLength(1));
    api.joinRecords.single['state'] = 'rejected';
    chat.live.onEvent('join_request.changed', {
      'groupId': '101',
      'joinRequestId': '1',
      'state': 'rejected',
    });
    await tester.pumpAndSettle();
    expect(find.text('申请加入'), findsOneWidget);
    await tester.enterText(field, '102');
    await tester.pump();
    await tap('查找群聊');
    await tap('直接加入');
    expect(chat.active!.room.membership, 'm102');
    expect(find.text('摄影交流'), findsOneWidget);
  });

  testWidgets(
    'review a pending request, refresh on push and restrict management to admins',
    (tester) async {
      final chat = await workspace(tester, const Size(400, 850));
      final api = chat.repo.api as PreviewApi;
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('入群审批'));
      await tester.tap(find.text('入群审批'));
      await tester.pumpAndSettle();
      expect(find.text('暂无待审申请'), findsOneWidget);
      final incoming = <String, dynamic>{
        'joinRequestId': '37',
        'applicantId': '12',
        'applicantName': '新成员',
        'groupId': '1',
        'state': 'pending',
        'message': '想加入讨论',
      };
      api.joinRecords.add(incoming);
      chat.live.onEvent('join_request.changed', {
        'groupId': '1',
        'state': 'pending',
        'joinRequestId': '37',
      });
      await tester.pumpAndSettle();
      expect(find.text('想加入讨论'), findsOneWidget);
      await tester.tap(find.text('通过'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '审批备注（申请人可见）'),
        ' 欢迎 ',
      );
      await tester.tap(find.text('确认通过'));
      await tester.pumpAndSettle();
      expect(incoming['state'], 'approved');
      expect(incoming['remark'], '欢迎');
      expect(find.text('暂无待审申请'), findsOneWidget);
      expect(chat.groupsAwaitingReview, isEmpty);
      await chat.setJoinPolicy(t, true);
      expect(t.room.openJoin, isTrue);
      api.rows.first['role'] = 'member';
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      expect(find.text('当前无法查看申请'), findsOneWidget);
      await expectLater(
        chat.review(t, JoinRequest.fromJson(incoming), false, ''),
        throwsA(isA<ChatError>()),
      );
    },
  );

  testWidgets(
    'group avatar is visible in chat and settings and only managers can edit',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 720));
      final api = chat.repo.api as PreviewApi;
      const url = '/api/v1/conversations/1/avatar?v=15';
      api.rows.first['avatarUrl'] = url;
      api.rows.first['role'] = 'member';
      await chat.sync();
      await tester.pumpAndSettle();
      final avatars = find.byWidgetPredicate(
        (w) => w is ChatAvatar && w.url == url,
      );
      expect(avatars, findsOneWidget);
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(avatars, findsOneWidget);
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      expect(find.text('更换群头像'), findsNothing);
      expect(find.text('删除群头像'), findsNothing);
      await tester.tap(avatars.last);
      await tester.pumpAndSettle();
      expect(find.text('群头像'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      api.rows.first['role'] = 'admin';
      await chat.sync();
      await tester.pumpAndSettle();
      expect(find.text('更换群头像'), findsOneWidget);
      await tester.tap(find.text('删除群头像'));
      await tester.pumpAndSettle();
      expect(chat.active!.room.avatarUrl, url);
      await tester.tap(find.text('删除头像'));
      await tester.pumpAndSettle();
      expect(chat.active!.room.avatarUrl, isNull);
      expect(find.text('设置群头像'), findsOneWidget);
      expect(avatars, findsNothing);
    },
  );
  testWidgets(
    'profile menu previews avatar removal and requires confirmation',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 710));
      chat.repo.me = const Person(
        '1',
        '林一',
        'member',
        '/api/v1/users/1/avatar?v=1',
      );
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('头像与昵称'));
      await tester.pumpAndSettle();
      expect(find.text('更换头像'), findsOneWidget);
      await tester.tap(find.text('删除头像'));
      await tester.pumpAndSettle();
      expect(find.text('撤销更改'), findsOneWidget);
      expect(chat.me.avatarUrl, isNotNull);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('删除当前头像？'), findsOneWidget);
      await tester.tap(find.text('删除头像'));
      await tester.pumpAndSettle();
      expect(chat.me.avatarUrl, isNull);
      expect(find.text('头像与昵称'), findsNothing);
    },
  );
  testWidgets(
    'offline workspace has a single retry banner, usable conversations and local history',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.reset);
      final api = _OfflineApi()..populate();
      final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'key'));
      await repo.refresh();
      final chat = ChatController(repo, () {}, restoreLocal: true);
      addTearDown(chat.dispose);
      await chat.sync();
      await tester.pumpWidget(
        MaterialApp(
          theme: const Palette(false).theme,
          home: Workspace(chat, logout: () {}, onTheme: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(ChatController.disconnected), findsOneWidget);
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(find.text(ChatController.disconnected), findsOneWidget);
      expect(find.byTooltip('发送附件'), findsNothing);
      expect(find.textContaining('那就三点见！', findRichText: true), findsOneWidget);
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      expect(find.text('解散群聊'), findsNothing);
      expect(find.text('设置群头像'), findsNothing);
      await tester.tap(find.text('群文件'));
      await tester.pumpAndSettle();
      expect(find.text('本机暂无已缓存附件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Windows accepts drops only in the visible chat and has no plus tray',
    (tester) async {
      const channel = WindowsFileDrop.channel;
      final messenger = tester.binding.defaultBinaryMessenger;
      List<int>? bounds;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'bounds');
        bounds = (call.arguments as List?)?.cast<int>();
        return null;
      });
      Future<void> hover(int id, bool? shift) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('hover', [id, shift])),
          null,
        );
        await tester.pump();
      }

      final chat = await workspace(tester, const Size(1030, 800));
      expect(bounds, isNull);
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('发送附件'), findsNothing);
      expect(find.byTooltip('选择文件'), findsOneWidget);
      expect(find.text('输入消息或拖入文件…'), findsOneWidget);
      expect(bounds!.take(4), [305, 0, 1030, 800]);
      final id = bounds!.last;
      await tester.enterText(find.byType(TextField).last, '草稿');
      await hover(id, false);
      expect(find.byTooltip('选择文件'), findsNothing);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(find.text('松开发送给「设计小组」'), findsOneWidget);
      await hover(id, true);
      expect(find.text('图片将按原图发送'), findsOneWidget);
      await hover(id, null);
      expect(find.byType(FileDropOverlay), findsNothing);
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      expect(bounds!.last, isNot(id));
      expect(bounds![2] - bounds![0], 64);
      await hover(id, false);
      expect(find.byType(FileDropOverlay), findsNothing);
      expect(find.byType(AvatarDropOverlay), findsNothing);
      await hover(bounds!.last, false);
      expect(find.byType(AvatarDropOverlay), findsOneWidget);
      await hover(bounds!.last, null);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(bounds, isNotNull);
      expect(chat.active!.draft, '草稿');
      await tester.tap(find.text('林夏').first);
      await tester.pumpAndSettle();
      expect(bounds!.last, isNot(id));
      await hover(id, false);
      expect(find.byType(FileDropOverlay), findsNothing);
      await hover(bounds!.last, false);
      expect(find.text('松开发送给「林夏」'), findsOneWidget);
      await hover(bounds!.last, null);
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pumpAndSettle();
      expect(bounds!.first, 0);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows opens files directly, supports multiselect and filters avatar images',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/file_selector'),
        (call) async {
          calls.add(call);
          if (call.arguments['multiple'] == true) {
            return ['相片.jpg', '会议记录.pdf'];
          }
          return null;
        },
      );
      final chat = await workspace(tester, const Size(1030, 800));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择文件'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'openFile');
      expect(calls.single.arguments['multiple'], isTrue);
      expect(find.text('相片.jpg'), findsOneWidget);
      expect(find.text('会议记录.pdf'), findsOneWidget);
      expect(find.text('确认发送（2）'), findsOneWidget);
      await tester.tap(find.text('原图上传'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect((chat.repo.api as PreviewApi).posted, isEmpty);
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置群头像'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(calls.last.method, 'openFile');
      expect(calls.last.arguments['multiple'], isFalse);
      expect(
        calls.last.arguments['acceptedTypeGroups'].single['extensions'],
        contains('png'),
      );
      expect(find.text('选择文件夹'), findsNothing);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows drop sends multiple files to the active chat and skips folders',
    (tester) async {
      const channel = WindowsFileDrop.channel;
      final messenger = tester.binding.defaultBinaryMessenger;
      int? target;
      messenger.setMockMethodCallHandler(channel, (call) async {
        target = (call.arguments as List?)?.last;
        return null;
      });
      final chat = await workspace(tester, const Size(650, 760));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(target, isNotNull);
      await tester.enterText(find.byType(TextField), '保留草稿');
      final root = Directory.systemTemp.createTempSync('tr-drop-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => root.path,
      );
      final files = [
        for (final name in ['一 份.txt', 'two.txt'])
          File('${root.path}/$name')..writeAsStringSync(name),
      ];
      final api = chat.repo.api as PreviewApi;
      final first = chat.active!.messages.length;
      await tester.runAsync(() async {
        final resp = await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('drop', [
              target,
              false,
              [files.first.path, root.path, files.last.path],
            ]),
          ),
          null,
        );
        channel.codec.decodeEnvelope(resp!);
      });
      // Each send awaits a real file copy and a fake-clock outbox write.
      for (var i = 0; i < 100 && api.posted.length < 2; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(chat.active!.messages.skip(first).map((m) => m.file!.name), [
        '一 份.txt',
        'two.txt',
      ]);
      expect(chat.active!.draft, '保留草稿');
      expect(find.text('暂不支持发送文件夹，请拖入文件'), findsOneWidget);
      expect(files.first.readAsStringSync(), '一 份.txt');
      expect(files.last.readAsStringSync(), 'two.txt');
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'typing replaces the plus with send and clearing restores both attachment actions',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 690));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '正在输入');
      await tester.pumpAndSettle();
      final plus = find.byTooltip('发送附件');
      expect(plus, findsNothing);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(chat.active!.draft, '正在输入');
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.byTooltip('发送'), findsNothing);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('文件'), findsOneWidget);
      expect(
        tester.getCenter(find.text('图片')).dy,
        greaterThan(tester.getCenter(find.byType(TextField)).dy),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('图片'), findsNothing);
      expect(chat.active!.draft, isEmpty);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.text('文件'), findsNothing);
      chat.stop();
    },
  );
  testWidgets(
    'avatar long press mentions and tap opens existing private chat',
    (tester) async {
      final chat = await workspace(tester, const Size(375, 760));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final avatar = find.byType(PersonAvatar).first;
      await tester.enterText(find.byType(TextField), '请 ');
      await tester.longPress(avatar);
      await tester.pumpAndSettle();
      expect(chat.active!.draft, '请 @林夏 ');
      expect(find.text('选择要 @ 的人'), findsNothing);
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(find.text('加好友'), findsOneWidget);
      await tester.tap(find.text('发起私聊'));
      await tester.pumpAndSettle();
      expect(chat.active!.room.group, isFalse);
      expect(chat.active!.room.title, '林夏');
      chat.stop();
    },
  );
  testWidgets('mention search inserts at caret and dismiss keeps typed text', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A你好');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'A@你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('选择要 @ 的人'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '搜索昵称'), '周');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '林夏'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '周航'));
    await tester.pumpAndSettle();
    expect(chat.active!.draft, 'A@周航 你好');
    expect(
      tester
          .widget<TextField>(find.byType(TextField))
          .controller!
          .selection
          .extentOffset,
      5,
    );
    await tester.enterText(find.byType(TextField), 'A@周航 你好＠');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(chat.active!.draft, 'A@周航 你好＠');
    chat.stop();
  });
  testWidgets('personal mention alone gets a background highlight', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Mentions('林一', [
              '林夏',
              '林一一',
            ]).render(context, '@林一一 @林夏 ＠林一', const TextStyle()),
          ),
        ),
      ),
    );
    final text = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .textSpan!;
    final spans = text.children!.whereType<TextSpan>().where(
      (s) => s.style?.backgroundColor != null,
    );
    expect(spans.single.text, '＠林一');
  });
  testWidgets('decline private request then accept group invitation', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.byTooltip('邀请收件箱'));
    await tester.pumpAndSettle();
    expect(find.text('许辰'), findsOneWidget);
    await tester.tap(find.text('拒绝').first);
    await tester.pumpAndSettle();
    expect(chat.inbox.single.title, '周末徒步');
    await tester.tap(find.text('同意'));
    await tester.pumpAndSettle();
    expect(chat.active!.room.title, '周末徒步');
    expect(chat.inbox, isEmpty);
    chat.stop();
  });
  testWidgets(
    'group owner sets recent history and browses group file categories',
    (tester) async {
      final chat = await workspace(tester, const Size(375, 760));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新成员可见历史'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近几条'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '可见条数'), '12');
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(chat.active!.room.historyPolicy, (mode: 'last', count: 12));
      expect(chat.active!.room.visibleFrom, 1);
      await tester.tap(find.text('群文件'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换为列表'), findsNothing);
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换为列表'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换为网格'), findsOneWidget);
      await tester.tap(find.text('视频'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换为列表'), findsOneWidget);
      await tester.tap(find.text('文件'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换为网格'), findsNothing);
      expect(find.byTooltip('切换为列表'), findsNothing);
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换为网格'), findsOneWidget);
      expect(find.text('暂无附件'), findsOneWidget);
      chat.stop();
    },
  );
  testWidgets(
    'media keeps portrait and landscape ratio with centered video overlay',
    (tester) async {
      for (final ratio in [3 / 4, 16 / 9, 1.0]) {
        for (final video in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: MediaBubble(
                  video: video,
                  child: AspectRatio(aspectRatio: ratio),
                ),
              ),
            ),
          );
          final bubble = find.byType(MediaBubble);
          final size = tester.getSize(bubble);
          expect(size.aspectRatio, closeTo(ratio, .0001));
          expect(size.width, lessThanOrEqualTo(296));
          expect(size.height, lessThanOrEqualTo(328));
          final play = find.byIcon(Icons.play_arrow_rounded);
          if (video) {
            expect(tester.getCenter(play), tester.getCenter(bubble));
          } else {
            expect(play, findsNothing);
          }
        }
      }
    },
  );
  testWidgets('creating an empty group opens its conversation', (tester) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.byTooltip('新建会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('群聊').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '群名称'), '周末计划');
    await tester.tap(find.text('创建群聊'));
    await tester.pumpAndSettle();
    expect(chat.active!.room.title, '周末计划');
    expect(find.text('还没有消息'), findsOneWidget);
    expect(find.text('输入消息…'), findsOneWidget);
    chat.stop();
  });

  testWidgets('backgrounding cancels a pending read receipt', (tester) async {
    final chat = await workspace(tester, const Size(360, 720));
    await tester.tap(find.text('林夏'));
    await tester.pump();
    chat.visibility(false);
    await tester.pump(const Duration(seconds: 1));
    expect(chat.active!.room.unread, 1);
    chat.stop();
  });

  testWidgets('login validates locally and toggles password visibility', (
    tester,
  ) async {
    await tester.pumpWidget(TrChat(store: MemoryStore()));
    await tester.pumpAndSettle();
    expect(find.text('登录 TR Chat'), findsOneWidget);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('请填写账号和密码'), findsOneWidget);
    await tester.tap(find.byTooltip('显示密码'));
    await tester.pump();
    expect(find.byTooltip('隐藏密码'), findsOneWidget);
  });
  testWidgets('phone navigation retains draft, sends and returns to filter', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.enterText(find.byType(TextField), '设计');
    await tester.pumpAndSettle();
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    expect(find.text('搜索会话'), findsNothing);
    await tester.enterText(find.byType(TextField), '今天见');
    await tester.tap(find.byTooltip('返回会话'));
    await tester.pumpAndSettle();
    expect(find.text('设计'), findsOneWidget);
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    expect(find.text('今天见'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(chat.active!.messages.last.text, '今天见');
    expect(chat.active!.pending, isEmpty);
    expect(chat.active!.draft, isEmpty);
    chat.stop();
  });
  testWidgets(
    'tablet shows details, collapses sidebar and opens group settings',
    (tester) async {
      final chat = await workspace(tester, const Size(768, 1024));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(find.text('搜索会话'), findsOneWidget);
      expect(find.text('输入消息…'), findsOneWidget);
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pumpAndSettle();
      expect(find.text('搜索会话'), findsNothing);
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      expect(find.text('解散群聊'), findsOneWidget);
      expect(find.text('管理员'), findsOneWidget);
      chat.stop();
    },
  );
  testWidgets('reading is deferred until the visible conversation settles', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(360, 720));
    await tester.tap(find.text('林夏'));
    await tester.pump();
    expect(chat.active!.room.unread, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.active!.room.unread, 1);
    await tester.pumpAndSettle();
    expect(chat.active!.room.unread, 1);
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pumpAndSettle();
    expect(chat.active!.room.unread, 0);
    chat.stop();
  });
}
