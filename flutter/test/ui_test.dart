import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerScrollEvent,
        kSecondaryButton,
        kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, MethodChannel, SystemChannels;
import 'package:tr_chat/application/performance.dart';
import 'package:tr_chat/application/desktop_window.dart';
import 'package:tr_chat/application/windows_clipboard.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/domain/timeline.dart';
import 'package:tr_chat/domain/alerts.dart';
import 'package:tr_chat/domain/downloads.dart';
import 'package:tr_chat/ui/message_banner.dart';
import 'package:tr_chat/ui/zoom_image.dart';
import 'package:tr_chat/application/incoming_files.dart';
import 'package:tr_chat/features/chat/incoming_files.dart';
import 'package:tr_chat/features/chat/recipient_picker.dart';
import 'package:tr_chat/ui/bubble_menu.dart';
import 'package:tr_chat/ui/bubble_press.dart';
import 'package:tr_chat/ui/reply.dart';
import 'package:tr_chat/ui/composer.dart';
import 'package:tr_chat/ui/selection_bar.dart';
import 'package:tr_chat/application/desktop_tray.dart';
import 'package:tr_chat/features/chat/thumbnail.dart';
import 'package:tr_chat/features/chat/attachment_view.dart';
import 'package:tr_chat/application/windows_file_drop.dart';
import 'package:tr_chat/ui/file_drop_overlay.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/live_connection.dart' as live;
import 'package:tr_chat/ui/chat_colors.dart';
import 'package:tr_chat/application/appearance.dart';
import 'package:tr_chat/ui/window_frame.dart';
import 'package:tr_chat/ui/conversation_transition.dart';
import 'package:tr_chat/features/chat/chat_view.dart';
import 'package:tr_chat/features/chat/image_gallery.dart';
import 'package:tr_chat/features/groups/group_files.dart';
import 'package:tr_chat/ui/file_card.dart';
import 'package:tr_chat/ui/file_list_row.dart';
import 'package:tr_chat/features/chat/mentions.dart';
import 'package:tr_chat/features/chat/chat_avatar.dart';
import 'package:tr_chat/features/chat/people.dart';
import 'package:tr_chat/ui/media_bubble.dart';
import 'package:tr_chat/features/conversations/workspace.dart';
import 'package:tr_chat/main.dart';

import 'support/fixtures.dart';

class _OfflineApi extends PreviewApi {
  @override
  Future<Person> identity() async => throw const ChatError('offline');
}

class _GalleryCache extends AttachmentCache {
  _GalleryCache(this.photo, this.bytes) : super.forCleanup(photo.parent);
  final File photo;
  final Uint8List bytes;
  final requested = <String>[];
  final missingThumbs = <String>{};

  @override
  Future<File?> lookup(
    Conversation room,
    Attachment file, {
    bool thumb = false,
  }) async => file.id == 'cached' ? photo : null;

  @override
  Future<Uint8List> thumbnail(Conversation room, Attachment file) async {
    if (missingThumbs.contains(file.id)) throw const ChatError('无缩略图', 404);
    return bytes;
  }

  @override
  Future<File> original(
    Conversation room,
    Attachment file, {
    void Function(double)? progress,
    bool background = false,
  }) async {
    requested.add(file.id);
    return photo;
  }
}

Future<void> waitForConfirmation(WidgetTester tester, int count) async {
  for (var i = 0; i < 80 && find.text('发送附件').evaluate().isEmpty; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pumpAndSettle();
  expect(find.text('确认发送（$count）'), findsOneWidget);
}

Finder originalUploadSwitch() => find.descendant(
  of: find.widgetWithText(TrMenuRow, '原图上传'),
  matching: find.byType(Switch),
);

Future<ChatController> workspace(
  WidgetTester tester,
  Size size, {
  AttachmentCache? cache,
  bool dismissOnOutsideTap = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final api = PreviewApi()..populate();
  final repo = ChatRepository(
    api,
    me,
    Outbox(MemoryStore(), 'test'),
    cache: cache,
  );
  await repo.refresh();
  final chat = ChatController(repo, () {});
  addTearDown(chat.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: trTheme(),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      builder: (context, child) => AccountTheme(
        chat,
        child: !dismissOnOutsideTap
            ? child!
            : Actions(
                actions: {
                  EditableTextTapOutsideIntent:
                      CallbackAction<EditableTextTapOutsideIntent>(
                        onInvoke: (event) => event.focusNode.unfocus(),
                      ),
                },
                child: child!,
              ),
      ),
      home: Workspace(chat, logout: () {}),
    ),
  );
  await tester.pumpAndSettle();
  return chat;
}

void main() {
  testWidgets('downloads opens from the sidebar, search and a notification', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('tr-download-view-');
    addTearDown(() => root.deleteSync(recursive: true));
    final cache = AttachmentCache.forCleanup(root);
    final chat = await workspace(tester, const Size(360, 740), cache: cache);
    expect(find.byTooltip('查看下载进度'), findsNothing);
    await tester.tap(find.byTooltip('账号与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    expect(find.text('没有正在下载的图片'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起账号菜单'));
    await tester.pumpAndSettle();

    final movie = DownloadItem(
      const Attachment('movie', '旅行.mp4', 8192, 'video/mp4'),
      Conversation.fromJson(summary(title: '旅行群')),
    );
    final document = DownloadItem(
      const Attachment('doc', '文件.pdf', 1234, 'application/pdf'),
      Conversation.fromJson(summary(title: '小张')),
    );
    cache.downloads
      ..start(movie)
      ..progress(movie, .25)
      ..enqueue(document);
    await tester.pump(const Duration(milliseconds: 250));
    final start = tester.getCenter(find.byTooltip('查看下载进度'));
    await tester.tap(find.byTooltip('查看下载进度'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final transition = tester.widget<ConversationReveal>(
      find.ancestor(
        of: find.text('文件下载'),
        matching: find.byType(ConversationReveal),
      ),
    );
    expect(transition.origin!.center, start);
    expect(transition.progress, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文件下载'));
    await tester.pumpAndSettle();
    expect(find.text('正在下载 · 1'), findsOneWidget);
    expect(find.text('旅行.mp4'), findsOneWidget);
    expect(find.text('旅行群'), findsOneWidget);
    expect(find.text('2.0 KiB / 8.0 KiB'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('等待中 · 1'), findsOneWidget);
    expect(find.text('文件.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停下载').first);
    await tester.pumpAndSettle();
    expect(find.text('已暂停 · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('继续下载'));
    await tester.pumpAndSettle();
    expect(find.text('等待中 · 2'), findsOneWidget);
    await tester.tap(find.byTooltip('管理下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部暂停'));
    await tester.pumpAndSettle();
    expect(find.text('已暂停 · 2'), findsOneWidget);
    final tabs = find.byType(TrTabs);
    final gap = tester.element(tabs).trAdaptive.space(12);
    final rows = find.byType(FileListRow);
    expect(
      tester.getTopLeft(find.text('已暂停 · 2')).dy -
          tester.getBottomLeft(tabs).dy,
      closeTo(gap, .01),
    );
    expect(
      tester.getTopLeft(rows.last).dy - tester.getBottomLeft(rows.first).dy,
      closeTo(gap, .01),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final payload = jsonEncode([chat.alerts.account, 'downloads']);
    for (var i = 0; i < 2; i++) {
      chat.alerts.open(payload);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('文件下载'));
    await tester.pumpAndSettle();
    expect(find.text('旅行.mp4'), findsOneWidget);
    await tester.tap(find.byTooltip('取消下载').first);
    await tester.pumpAndSettle();
    expect(find.text('已暂停 · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('取消下载'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('没有下载文件'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('账号与外观'), findsOneWidget);
    expect(find.byTooltip('查看下载进度'), findsNothing);
  });

  testWidgets(
    'tapping outside closes the mobile keyboard and preserves the input',
    (tester) async {
      await tester.pumpWidget(TrChat(store: MemoryStore()));
      await tester.pumpAndSettle();
      final account = find.byType(TextField).first;
      await tester.enterText(account, 'tr-chat');
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('登录 TR Chat'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('tr-chat'), findsOneWidget);
      await tester.tap(account);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.byType(TextField).last);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'custom app surface survives restart independently of light and dark colors',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await chat.appearance.save({'light.canvas': 0xffe1eef4});
      await tester.pumpAndSettle();
      BuildContext current() => tester.element(find.byType(Workspace));
      expect(current().ui.canvas, const Color(0xffe1eef4));
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('外观设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义预设'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用背景'));
      await tester.pumpAndSettle();
      expect(find.byType(TrColorPicker), findsOneWidget);
      final hex = find.byType(TextField).last;
      final before = tester.widget<TextField>(hex).controller!.text;
      await tester.drag(find.byType(TrColorPicker), const Offset(60, -32));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(hex).controller!.text, isNot(before));
      await tester.enterText(hex, '18212C');
      await tester.pump();
      await tester.tap(find.text('应用颜色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(current().ui.dark, isTrue);
      expect(
        Theme.of(current()).scaffoldBackgroundColor,
        const Color(0xff18212c),
      );
      expect(current().chatColor(ChatColor.background), current().ui.canvas);
      expect(current().ui.panel, isNot(const TrPalette(true).panel));
      final saved = Appearance(chat.repo.outbox);
      await saved.restore();
      expect(saved.custom, isTrue);
      expect(saved.colors['custom.canvas'], 0xff18212c);
      await chat.appearance.setMode(ThemeMode.light);
      await tester.pumpAndSettle();
      expect(current().ui.canvas, const Color(0xffe1eef4));
      await saved.restore();
      expect(saved.custom, isFalse);
      expect(saved.colors['custom.canvas'], 0xff18212c);
    },
  );

  testWidgets(
    'incoming batches wait for a writable destination and explicit confirmation',
    (tester) async {
      final api = PreviewApi()..populate();
      final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'share'));
      await repo.refresh();
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      final inbox = IncomingFiles()..add(['one.png', 'two.pdf']);
      addTearDown(inbox.dispose);
      final room = chat.repo.rooms['2']!;
      room.room = room.room.asReadOnly();
      await tester.pumpWidget(
        MaterialApp(
          home: IncomingFileHost(inbox, chat, child: const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('发送到'), findsOneWidget);
      expect(find.text(room.room.title), findsNothing);
      await tester.enterText(find.byType(TextField), '设计');
      await tester.pumpAndSettle();
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(find.text('确认发送（2）'), findsOneWidget);
      expect(find.text('原图上传'), findsOneWidget);
      expect(find.text('two.pdf'), findsOneWidget);
      inbox.add(['another.txt']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('another.txt'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('发送到'), findsNothing);
      expect(repo.outbox.items, isEmpty);
      expect(chat.active, isNull);
    },
  );

  testWidgets(
    'forward a whole bubble to a private chat or group without consuming drafts',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final source = chat.active!;
      final message = source.messages.last;
      final api = chat.repo.api as PreviewApi;
      for (final id in ['2', '3']) {
        final target = chat.repo.rooms[id]!..draft = '未发送的草稿';
        await tester.longPress(
          find.descendant(
            of: find.byType(BubblePress),
            matching: find.text(message.text),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('转发'), findsOneWidget, reason: 'target $id');
        await tester.tap(find.text('转发'));
        await tester.pumpAndSettle();
        expect(find.text('转发到其他应用'), findsOneWidget);
        final recipients = find.byType(RecipientTile);
        final gap = tester.element(recipients.first).trAdaptive.space(12);
        expect(
          tester.getTopLeft(recipients.at(1)).dy -
              tester.getBottomLeft(recipients.first).dy,
          closeTo(gap, .01),
        );
        await tester.enterText(
          find.descendant(
            of: find.byType(RecipientPicker),
            matching: find.byType(TextField),
          ),
          target.room.title,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(RecipientTile));
        await tester.pumpAndSettle();
        expect(find.text('确认转发'), findsOneWidget);
        expect(api.messages[id]!.last.text, isNot(message.text));
        await tester.tap(find.widgetWithText(FilledButton, '发送'));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump(const Duration(milliseconds: 60));
        expect(api.messages[id]!.last.text, message.text);
        expect(api.messages[id]!.last.clientId, isNot(message.clientId));
        expect(target.draft, '未发送的草稿');
        expect(chat.active, same(source));
        expect(target.pending, isEmpty);
        expect(find.text('已转发给 ${target.room.title}'), findsOneWidget);
        // Step the clock past the toast timer and its fade-out.
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text('已转发给 ${target.room.title}'), findsNothing);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'attachments can be forwarded from a bubble and the group file list',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final source = chat.active!;
      final api = chat.repo.api as PreviewApi;
      const file = Attachment('42', 'notes.txt', 3, 'text/plain');
      final message = Message(
        '8',
        '1',
        me.id,
        'c8',
        '',
        DateTime.now(),
        8,
        file: file,
      );
      api.messages['1']!.add(message);
      api.rows.first.addAll({
        'latestSeq': '8',
        'lastMessage': message.toJson(),
      });
      chat.live.onEvent('message.created', {
        'membershipId': source.room.membership,
        'message': message.toJson(),
      });
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(FileCard));
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发'));
      await tester.pumpAndSettle();
      for (final id in ['2', '3']) {
        if (id == '3') {
          Navigator.of(
            tester.element(find.byType(ChatView)),
            rootNavigator: true,
          ).push(
            MaterialPageRoute<void>(
              builder: (_) => GroupFiles(chat, source, locate: (_, _, _) {}),
            ),
          );
          await tester.pumpAndSettle();
          await tester.longPress(find.text(file.name));
          await tester.pumpAndSettle();
          expect(find.text('定位到消息'), findsOneWidget);
          await tester.tap(find.text('转发'));
          await tester.pumpAndSettle();
        }
        final target = chat.repo.rooms[id]!;
        expect(find.text('转发到其他应用'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byType(RecipientPicker),
            matching: find.byType(TextField),
          ),
          target.room.title,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(RecipientTile));
        await tester.pumpAndSettle();
        expect(find.text('确认转发'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(FileCard),
            matching: find.text(file.name),
          ),
          findsWidgets,
        );
        await tester.tap(find.widgetWithText(FilledButton, '发送'));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump(const Duration(milliseconds: 60));
        final sent = api.messages[id]!.last;
        expect(sent.file!.id, isNot(file.id));
        expect(sent.file!.name, file.name);
        expect(target.pending, isEmpty);
        expect(find.text('已转发给 ${target.room.title}'), findsOneWidget);
        // Step the clock so the toast timer and its exit animation both run;
        // a single big pump leaves the exiting bar in the tree.
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'external text sharing reveals just the message, and no stale file paths',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final message = chat.active!.messages.last;
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      MethodCall? shared;
      messenger.setMockMethodCallHandler(channel, (call) async {
        shared = call;
        return 'ok';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.longPress(find.text(message.text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发到其他应用'));
      await tester.pumpAndSettle();
      expect(shared?.method, 'share');
      expect(shared?.arguments['text'], message.text);
      expect(shared?.arguments['paths'] ?? [], isEmpty);
      expect(find.byType(RecipientPicker), findsNothing);
      expect((chat.repo.api as PreviewApi).posted, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'deleting a direct conversation requires confirmation and closes it',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('林夏'));
      await tester.pumpAndSettle();
      final room = chat.active!;
      await tester.tap(find.byTooltip('用户详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除私聊'));
      await tester.pumpAndSettle();
      expect(find.textContaining('永久清空双方'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(chat.active, same(room));
      await tester.tap(find.text('删除私聊'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(chat.active, isNull);
      expect(chat.repo.rooms.containsKey(room.room.id), isFalse);
      expect(find.text('用户详情'), findsNothing);
      expect(find.text('林夏'), findsNothing);
      expect(find.text('设计小组'), findsOneWidget);
    },
  );

  testWidgets(
    'a read-only conversation keeps local text and offers a fresh invitation',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('林夏'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final text = t.messages.last.text;
      final row = (chat.repo.api as PreviewApi).rows[1];
      row.addAll(t.room.asReadOnly().header);
      row.remove('lastMessage');
      chat.live.onEvent('conversation.changed', {
        'active': true,
        'readOnly': true,
        'conversationId': t.room.id,
        'membershipId': t.room.membership,
      });
      await tester.pumpAndSettle();
      expect(find.byType(Composer), findsNothing);
      expect(find.text(text), findsOneWidget);
      expect(find.text('私聊已结束，仅可查看本机记录'), findsOneWidget);
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('回复'), findsNothing);
      expect(find.text('撤回'), findsNothing);
      await tester.tapAt(const Offset(330, 240));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新申请'));
      await tester.pumpAndSettle();
      expect(find.text('删除私聊'), findsOneWidget);
      await tester.tap(find.text('重新申请私聊'));
      await tester.pumpAndSettle();
      expect(chat.sentInvitations.values, contains('2'));
      expect(t.room.readOnly, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'holding a bubble scales only its contents and preserves selection',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final target = find.text(chat.active!.messages.last.text);
      final press = find.ancestor(
        of: target,
        matching: find.byType(BubblePress),
      );
      final scale = find.descendant(
        of: press,
        matching: find.byType(AnimatedScale),
      );
      final bounds = tester.getRect(press);
      double value() => tester.widget<AnimatedScale>(scale).scale;
      final hold = await tester.startGesture(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 90));
      expect(value(), 1);
      await tester.pump(const Duration(milliseconds: 110));
      await tester.pump(const Duration(milliseconds: 400));
      expect(value(), .95);
      expect(tester.getRect(press), bounds);
      await hold.up();
      await tester.pumpAndSettle();
      expect(value(), 1);
      expect(find.byType(BubbleMenu), findsOneWidget);
      await tester.tapAt(const Offset(350, 140));
      await tester.pumpAndSettle();
      await chat.performance.save(animations: false);
      await tester.pumpAndSettle();
      final held = await tester.startGesture(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 360));
      expect(value(), 1);
      await held.cancel();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'cross-tab navigation passes each page and finger drags drive the same lens',
    (tester) async {
      await workspace(tester, const Size(390, 820));
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      final lens = find.byKey(const ValueKey('liquid-lens'));
      final first = tester.getCenter(find.text('全部'));
      final last = tester.getCenter(find.text('私聊'));
      void checkLens() {
        final x = first.dx + (last.dx - first.dx) * pages.page! / 3;
        expect(tester.getCenter(lens).dx, closeTo(x, 1));
      }

      await tester.tap(find.text('私聊'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(pages.page, inExclusiveRange(.65, 1.5));
      checkLens();
      await tester.pump(const Duration(milliseconds: 90));
      expect(pages.page, inExclusiveRange(1.5, 2.6));
      checkLens();
      await tester.pumpAndSettle();
      expect(pages.page, 3);
      expect(lens, findsNothing);
      final gesture = await tester.startGesture(last);
      await gesture.moveTo((first + last) / 2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(pages.page, closeTo(1.5, .02));
      checkLens();
      await gesture.moveTo(tester.getCenter(find.text('未读')));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(pages.page, 1);
      final swipe = await tester.startGesture(const Offset(330, 330));
      await swipe.moveBy(const Offset(-246, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(pages.page, closeTo(1.63, .02));
      checkLens();
      await swipe.up();
      await tester.pumpAndSettle();
      expect(pages.page, 2);
      await tester.tap(find.text('全部'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      await tester.tap(find.text('私聊'));
      await tester.pumpAndSettle();
      expect(pages.page, 3);
      expect(lens, findsNothing);
    },
  );

  testWidgets(
    'wide sidebar slides both ways and preserves search, draft and interrupted motion',
    (tester) async {
      final chat = await workspace(tester, const Size(1030, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '设计');
      await tester.enterText(find.byType(TextField).last, '仍在输入');
      await tester.pumpAndSettle();
      final pane = find.byType(ChatView);
      double left() => tester.getTopLeft(pane).dx;
      final width = left();
      expect(width, 381);
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(left(), inExclusiveRange(0, width / 2));
      await tester.pumpAndSettle();
      expect(left(), 0);
      expect(find.text('设计'), findsNothing);
      expect(find.text('仍在输入'), findsOneWidget);
      await tester.tap(find.byTooltip('展开侧栏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final partial = left();
      expect(partial, inExclusiveRange(width / 2, width));
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pump();
      expect(left(), closeTo(partial, .1));
      await tester.pumpAndSettle();
      expect(left(), 0);
      await chat.performance.save(animations: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('展开侧栏'));
      await tester.pump();
      expect(left(), width);
      expect(find.text('设计'), findsOneWidget);
      expect(chat.active!.draft, '仍在输入');
    },
  );

  for (final width in [390.0, 1030.0]) {
    testWidgets(
      'group panel flies from the pressed button and eases out at $width',
      (tester) async {
        final chat = await workspace(tester, Size(width, 820));
        await chat.performance.save(durationMs: 800);
        await tester.pumpAndSettle();
        await tester.tap(find.text('设计小组'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          tester
              .widget<ConversationReveal>(find.byType(ConversationReveal))
              .progress,
          closeTo(.5, .01),
        );
        await tester.pumpAndSettle();
        final button = find.byTooltip('群聊信息');
        final source = tester.getCenter(button);
        final shell = find.byKey(const ValueKey('panel-flight'));
        await tester.tap(button);
        await tester.pump();
        await tester.pump();
        expect(tester.getCenter(shell), source);
        await tester.pump(const Duration(milliseconds: 200));
        final quarter = tester.getSize(shell);
        await tester.pump(const Duration(milliseconds: 200));
        final half = tester.getSize(shell);
        expect(
          quarter.width - tester.getSize(button).width,
          greaterThan(half.width - quarter.width),
        );
        await tester.pump(const Duration(milliseconds: 390));
        expect(shell, findsOneWidget);
        await tester.pumpAndSettle();
        expect(shell, findsNothing);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect((tester.getCenter(shell) - source).distance, lessThan(42));
        await tester.pumpAndSettle();
        expect(find.byType(TrPanelDialog), findsNothing);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 130));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(TrPanelDialog), findsNothing);
        expect(shell, findsNothing);
      },
    );
  }

  testWidgets(
    'animation settings survive restart and disabling skips chat, glass and dialog flights',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('性能设置'));
      await tester.pumpAndSettle();
      expect(find.text('400 毫秒'), findsOneWidget);
      final slider = find.byType(Slider);
      await tester.tapAt(tester.getCenter(slider) + const Offset(84, 0));
      await tester.pumpAndSettle();
      final value = tester.widget<Slider>(slider).value.toInt();
      expect(value, greaterThan(400));
      await tester.tap(find.text('界面动画'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).onChanged, isNull);
      final restored = PerformanceSettings(chat.repo.outbox);
      await restored.restore();
      expect(restored.animations, isFalse);
      expect(restored.durationMs, value);
      expect(restored.autoplay, isTrue);
      restored.dispose();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起账号菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('群聊'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('liquid-lens')), findsNothing);
      await tester.tap(find.text('设计小组'));
      await tester.pump();
      expect(
        tester
            .widget<ConversationReveal>(find.byType(ConversationReveal))
            .progress,
        1,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pump();
      await tester.pump();
      expect(
        ModalRoute.of(tester.element(find.byType(TrPanelDialog)))!
            .animation!
            .isCompleted,
        isTrue,
      );
      expect(find.byKey(const ValueKey('panel-flight')), findsNothing);
    },
  );

  testWidgets(
    'group member details open in place and return to the same panel',
    (tester) async {
      await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      final member = find
          .descendant(
            of: find.byType(TrPanelDialog),
            matching: find.byType(PersonAvatar),
          )
          .first;
      await tester.ensureVisible(member);
      await tester.pumpAndSettle();
      final source = tester.getCenter(member);
      await tester.tap(member);
      await tester.pump();
      await tester.pump();
      expect(
        tester.getCenter(find.byKey(const ValueKey('panel-flight'))),
        source,
      );
      await tester.pumpAndSettle();
      expect(find.text('用户详情'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TrPanelDialog), findsOneWidget);
      expect(tester.getCenter(member), source);
    },
  );

  testWidgets('liquid lens only appears during tap or drag and follows theme', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 800));
    const color = Color(0xff7b23a5);
    await chat.appearance.save({'light.accent': color.toARGB32()});
    await tester.pumpAndSettle();
    final lens = find.byKey(const ValueKey('liquid-lens'));
    bool sampling() => tester
        .widget<SnapshotWidget>(
          find.descendant(
            of: find.byType(TrFloatingFilters),
            matching: find.byType(SnapshotWidget),
          ),
        )
        .controller
        .allowSnapshotting;
    expect(lens, findsNothing);
    expect(sampling(), isFalse);
    expect(tester.widget<Text>(find.text('全部')).style!.color, color);
    await tester.tap(find.text('群聊'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 115));
    expect(lens, findsOneWidget);
    expect(sampling(), isTrue);
    expect(tester.getSize(lens).height, greaterThan(66));
    await tester.pumpAndSettle();
    expect(lens, findsNothing);
    expect(sampling(), isFalse);
    final drag = await tester.startGesture(tester.getCenter(find.text('群聊')));
    await drag.moveBy(const Offset(-45, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(sampling(), isTrue);
    expect(tester.getSize(lens).width, greaterThan(130));
    await drag.up();
    await tester.pumpAndSettle();
    expect(sampling(), isFalse);
    await chat.performance.save(animations: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('私聊'));
    await tester.pump();
    expect(lens, findsNothing);
    expect(sampling(), isFalse);
    expect(tester.widget<Text>(find.text('私聊')).style!.color, color);
    await chat.performance.save(glass: false, animations: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(lens, findsNothing);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('账号与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('性能设置'));
    await tester.pumpAndSettle();
    expect(tester.element(find.text('玻璃效果')).accent, color);
  });

  testWidgets(
    'Windows dragging out of a hovered tab leaves only the glass lens',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 780));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final start = tester.getCenter(find.text('未读'));
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(start);
      await tester.pumpAndSettle();
      final hoverColor = Theme.of(tester.element(find.text('未读'))).hoverColor;
      final hover = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is ShapeDecoration &&
            (w.decoration as ShapeDecoration).shape is StadiumBorder &&
            (w.decoration as ShapeDecoration).color == hoverColor,
      );
      expect(hover, findsOneWidget);
      await mouse.down(start);
      await tester.pump(const Duration(milliseconds: 700));
      await mouse.moveBy(const Offset(-12, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await mouse.moveTo(tester.getCenter(find.text('全部')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('liquid-lens')), findsOneWidget);
      expect(hover, findsNothing);
      expect(
        tester.widget<InkWell>(find.widgetWithText(InkWell, '未读')).hoverColor,
        Colors.transparent,
      );
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'unread mentions replace latest preview and jump across history pages',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 790));
      final api = chat.repo.api as PreviewApi;
      final rows = api.messages['1']!;
      for (int seq = 8; seq <= 97; seq++) {
        final text = seq == 10
            ? '@林一 这里有第一条'
            : seq == 48
            ? '＠林一 这是第二条'
            : '普通消息 $seq';
        rows.add(
          Message('m$seq', '1', '2', 'c$seq', text, DateTime.now(), seq),
        );
      }
      api.rows.first.addAll(
        summary(
          membership: 'm1',
          latest: rows.length,
          unread: 90,
          last: rows.last,
        ),
      );
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      expect(find.text('[有人@我] @林一 这里有第一条'), findsOneWidget);
      expect(find.text('普通消息 97'), findsNothing);
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(chat.active!.room.read, 97);
      expect(find.text('2 条@我'), findsOneWidget);
      await tester.tap(find.text('2 条@我'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('m10')).hitTestable(), findsOneWidget);
      expect(find.text('有人@我'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭提醒'));
      await tester.pumpAndSettle();
      expect(find.text('有人@我'), findsNothing);
      await tester.tap(find.byTooltip('返回会话'));
      await tester.pumpAndSettle();
      expect(find.text('普通消息 97'), findsOneWidget);
      expect(find.textContaining('[有人@我]'), findsNothing);
    },
  );

  testWidgets('unread reminder stays at the live edge until tapped', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 790));
    final api = chat.repo.api as PreviewApi;
    chat.repo.rooms['2']!.dismissUnreadJump();
    final messages = api.messages['2']!..clear();
    for (var seq = 1; seq <= 45; seq++) {
      messages.add(
        Message(
          'direct-$seq',
          '2',
          '2',
          'client-direct-$seq',
          '私聊消息 $seq',
          DateTime.now().subtract(Duration(minutes: 45 - seq)),
          seq,
        ),
      );
    }
    api.rows[1].addAll(
      summary(
        id: '2',
        membership: 'm2',
        title: '林夏',
        group: false,
        latest: 45,
        unread: 35,
        last: messages.last,
      ),
    );
    await chat.sync(full: true);
    await tester.pumpAndSettle();

    await tester.tap(find.text('林夏').first);
    await tester.pumpAndSettle();
    expect(find.text('私聊消息 45'), findsOneWidget);
    expect(find.text('私聊消息 11'), findsNothing);
    expect(find.text('35 条未读'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.active!.room.read, 45);
    expect(find.text('35 条未读'), findsOneWidget);
    await tester.tap(find.text('35 条未读'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('direct-11')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('35 条未读'), findsNothing);
  });

  testWidgets('private conversations do not offer @ input or avatar actions', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 790));
    await tester.tap(find.text('林夏').first);
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    await tester.enterText(input, '@');
    await tester.pumpAndSettle();
    expect(find.text('选择要 @ 的人'), findsNothing);

    await tester.enterText(input, '文字保留');
    final avatar = find.byType(PersonAvatar).first;
    await tester.longPress(avatar);
    await tester.pumpAndSettle();
    expect(chat.active!.draft, '文字保留');
    expect(find.text('@林夏'), findsNothing);
    expect(tester.widget<PersonAvatar>(avatar).onMention, isNull);
  });

  testWidgets('desktop reply swipe fills the message row outside the bubble', (
    tester,
  ) async {
    await workspace(tester, const Size(390, 790));
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    const text = '下午三点一起过一遍手机端的效果吧。';
    final message = find.text(text);
    await tester.ensureVisible(message);
    await tester.pumpAndSettle();
    final swipe = find.ancestor(of: message, matching: find.byType(SwipeReply));
    final bounds = tester.getRect(swipe);
    expect(bounds.width, greaterThan(300));
    expect(tester.widget<SwipeReply>(swipe).onReply, isNotNull);

    final drag = await tester.startGesture(
      Offset(bounds.right - 8, bounds.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-80, 0));
    await tester.pump();
    final translation = tester.widget<Transform>(
      find.descendant(
        of: swipe,
        matching: find.byKey(const ValueKey('swipe-reply-translation')),
      ),
    );
    expect(translation.transform.getTranslation().x, lessThan(-1));
    await drag.up();
    await tester.pumpAndSettle();
  });

  testWidgets('floating direct filter and drawer settings persist by account', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(320, 640));
    expect(tester.getCenter(find.byTooltip('账号与外观')).dy, lessThan(80));
    expect(tester.getCenter(find.text('私聊')).dy, greaterThan(560));
    await tester.tap(find.text('私聊'));
    await tester.pumpAndSettle();
    expect(find.text('林夏'), findsOneWidget);
    expect(find.text('设计小组'), findsNothing);
    await tester.tap(find.byTooltip('账号与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('性能设置'));
    await tester.pumpAndSettle();
    for (final text in ['自动播放动图', '玻璃效果']) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }
    final restored = PerformanceSettings(chat.repo.outbox);
    await restored.restore();
    expect(restored.autoplay, isFalse);
    expect(restored.glass, isFalse);
    expect(find.text('动态头像'), findsNothing);
    restored.dispose();
  });

  testWidgets('dragging the floating bar moves the list before release', (
    tester,
  ) async {
    await workspace(tester, const Size(760, 680));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('全部')),
    );
    await gesture.moveTo(tester.getCenter(find.text('群聊')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byKey(const ValueKey('liquid-lens')), findsOneWidget);
    expect(find.text('林夏'), findsNothing);
    expect(find.text('设计小组'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('林夏'), findsNothing);
    expect(find.text('设计小组'), findsOneWidget);
    await tester.dragFrom(
      tester.getCenter(find.text('群聊')),
      const Offset(68, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('林夏'), findsOneWidget);
    expect(find.text('设计小组'), findsNothing);
  });

  testWidgets(
    'custom Android menu copies the selected range and supports select all',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final original = chat.active!.messages.lastWhere(
        (m) => m.sender == me.id,
      );
      final target = find.text(original.text);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'];
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.longPress(target);
      await tester.pumpAndSettle();
      expect(find.byType(BubbleMenu), findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      final editable = tester
          .widgetList<EditableText>(find.byType(EditableText))
          .firstWhere((w) => w.controller.text == original.text);
      final selection = editable.controller.selection;
      expect(selection.isCollapsed, isFalse);
      expect(selection.textInside(original.text), isNot(original.text));
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(copied, selection.textInside(original.text));
      await tester.longPress(target);
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(
        editable.controller.selection.textInside(original.text),
        original.text,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'touching outside a message clears selection without consuming the tap',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final rows = chat.active!.messages;
      final text = rows.last.text;
      final target = find.text(text);
      for (final where in ['background', 'other', 'composer']) {
        await tester.longPress(target);
        await tester.pumpAndSettle();
        final editable = tester
            .widgetList<EditableText>(find.byType(EditableText))
            .firstWhere((w) => w.controller.text == text);
        expect(editable.controller.selection.isCollapsed, isFalse);
        expect(find.byType(BubbleMenu), findsOneWidget);
        if (where == 'background') {
          await tester.tapAt(Offset(370, tester.getCenter(target).dy));
        } else if (where == 'other') {
          await tester.tap(find.text(rows[rows.length - 2].text));
        } else {
          await tester.tap(find.byType(TextField).last);
        }
        await tester.pumpAndSettle();
        expect(find.byType(BubbleMenu), findsNothing, reason: where);
        expect(
          editable.controller.selection.isCollapsed,
          isTrue,
          reason: where,
        );
        if (where == 'composer') {
          expect(
            tester
                .widget<TextField>(find.byType(TextField).last)
                .focusNode!
                .hasFocus,
            isTrue,
          );
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'list requests only autoplay originals, including when thumbnails fail',
    (tester) async {
      final photo = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
      final cache = _GalleryCache(
        photo,
        (await tester.runAsync(photo.readAsBytes))!,
      )..missingThumbs.addAll(['photo', 'video', 'sticker', 'large', 'small']);
      final repo = ChatRepository(
        PreviewApi(),
        me,
        Outbox(MemoryStore(), 'list'),
        cache: cache,
      );
      final t = Timeline(Conversation.fromJson(summary()));
      repo.rooms[t.room.id] = t;
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      const files = [
        Attachment('photo', 'a.jpg', 30000, 'image/jpeg'),
        Attachment('video', 'b.mp4', 12000000, 'video/mp4'),
        Attachment('sticker', 'c.png', 3000, 'image/png', isSticker: true),
        Attachment(
          'large',
          'd.gif',
          Attachment.autoImageLimit + 1,
          'image/gif',
          isAnimated: true,
        ),
        Attachment(
          'small',
          'e.gif',
          Attachment.autoImageLimit,
          'image/gif',
          isAnimated: true,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: trTheme(),
          home: Scaffold(
            body: Column(
              children: [
                for (final file in files)
                  SizedBox(
                    width: 120,
                    height: 100,
                    child: Thumbnail(
                      chat,
                      t,
                      file,
                      messageId: file.id,
                      compact: true,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(cache.requested, ['small']);
      await chat.performance.save(autoplay: false);
      await tester.pump();
      expect(cache.requested, ['small']);
    },
  );

  testWidgets(
    'cached large photo opens from disk and the next missing photo stays opt-in',
    (tester) async {
      final image = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
      final cache = _GalleryCache(
        image,
        (await tester.runAsync(image.readAsBytes))!,
      );
      final repo = ChatRepository(
        PreviewApi(),
        me,
        Outbox(MemoryStore(), 'gallery'),
        cache: cache,
      );
      final t = Timeline(Conversation.fromJson(summary()));
      repo.rooms[t.room.id] = t;
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: trTheme(),
          home: ImageGallery(
            chat,
            t,
            [
              for (final id in ['cached', 'uncached'])
                (
                  messageId: id,
                  seq: id == 'cached' ? 1 : 2,
                  file: Attachment(
                    id,
                    'photo.jpg',
                    6 * 1024 * 1024,
                    'image/jpeg',
                  ),
                ),
            ],
            initialIndex: 0,
            fromFiles: false,
            showGrid: (_) {},
            locate: (_, _, _) {},
          ),
        ),
      );
      await tester.pump();
      final view = find.byType(AttachmentView);
      expect(tester.widget<AttachmentView>(view).previewOnly, isFalse);
      expect(tester.state<AttachmentViewState>(view).local, same(image));
      expect(find.textContaining('显示原图'), findsNothing);
      await tester.tap(find.byType(Thumbnail).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('显示原图  6.0 MiB'), findsOneWidget);
      expect(cache.requested, isEmpty);
    },
  );

  testWidgets('large gallery originals are opt-in separately per photo', (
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
            for (final id in ['1-1', '1-2'])
              (
                messageId: id,
                seq: int.parse(id.split('-').last),
                file: Attachment(
                  id,
                  'image.jpg',
                  Attachment.autoImageLimit + 1,
                  'image/jpeg',
                ),
              ),
          ],
          initialIndex: 0,
          fromFiles: true,
          showGrid: (_) {},
          locate: (_, _, _) {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(
      tester
          .widget<AttachmentView>(find.byType(AttachmentView).first)
          .previewOnly,
      isTrue,
    );
    expect(
      tester.getCenter(find.text('显示原图  5.0 MiB')).dy,
      lessThan(tester.getCenter(find.byType(Thumbnail).first).dy),
    );
    await tester.tap(find.text('显示原图  5.0 MiB'));
    await tester.pump();
    expect(find.textContaining('显示原图'), findsNothing);
    await tester.tap(find.byType(Thumbnail).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('显示原图  5.0 MiB'), findsOneWidget);
    expect(find.text('2 / 2'), findsNothing);
    expect(
      tester.widget<AttachmentView>(find.byType(AttachmentView).last).messageId,
      '1-2',
    );
  });
  testWidgets(
    'chat and both group file layouts render small animated originals',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      final t = chat.repo.rooms['1']!;
      const file = Attachment(
        'small',
        'a.webp',
        Attachment.autoImageLimit,
        'image/webp',
        isAnimated: true,
      );
      final api = chat.repo.api as PreviewApi;
      api.files.paths[file.id] = File(
        'tool/media/flutter_assets/preview/gecko-320-213.jpg',
      ).absolute;
      final nav = Navigator.of(tester.element(find.byType(Workspace)));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Column(
              children: [
                for (final (i, compact) in [false, true, true].indexed)
                  SizedBox(
                    height: 140,
                    width: 180,
                    child: Thumbnail(
                      chat,
                      t,
                      file,
                      compact: compact,
                      messageId: 'item-$i',
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(find.text('动图'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(Thumbnail).first,
          matching: find.text('动图'),
        ),
        findsNothing,
      );
      expect(
        tester
            .widgetList<Image>(find.byType(Image))
            .where((w) => w.image is ResizeImage),
        hasLength(3),
      );
      await chat.performance.save(autoplay: false);
      await tester.pump();
      expect(
        tester
            .widgetList<Image>(find.byType(Image))
            .where((w) => w.image is ResizeImage),
        isEmpty,
      );
      final roundTrip = Attachment.fromJson(file.toJson());
      expect(roundTrip.autoAnimate, isTrue);
      expect(
        Attachment.fromJson({...file.toJson(), 'size': '5242881'}).autoAnimate,
        isFalse,
      );
      expect(
        Attachment.fromJson({...file.toJson()}..remove('isAnimated'))
            .autoAnimate,
        isFalse,
      );
    },
  );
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
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => GroupFiles(chat, t, locate: (_, _, _) {}),
        ),
      );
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

  testWidgets(
    'Windows tray paints only visible unread cards with Flutter at monitor DPI',
    (tester) async {
      final chat = await workspace(tester, const Size(1100, 730));
      const channel = MethodChannel('test/tray');
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final tray = DesktopTray(chat, channel);
      addTearDown(() {
        tray.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      chat.repo.rooms['1']!.room.unread = 3;
      chat.repo.rooms['2']!.room.unread = 1;
      await tester.runAsync(() async {
        tray.updateTheme(tester.element(find.byType(Workspace)));
        await tray.render([1, 0, 2, 120]);
        await tray.render([2, 1, 1, 144]);
      });
      final frames = calls
          .where((c) => c.method == 'trayPixels')
          .map((c) => c.arguments.last as Uint8List)
          .toList();
      expect(frames.map((f) => f.length), [400 * 310 * 4, 480 * 264 * 4]);
      expect(frames.every((f) => f.any((v) => v > 0)), isTrue);
      expect(chat.repo.rooms['1']!.room.unread, 3);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'file menu locates older history through group details without dismissing mentions',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 790));
      final api = chat.repo.api as PreviewApi;
      final rows = api.messages['1']!;
      for (var seq = 8; seq <= 88; seq++) {
        rows.add(
          Message(
            'msg-$seq',
            '1',
            '2',
            'c$seq',
            seq == 75 ? '@林一 你好' : '记录 $seq',
            DateTime.now(),
            seq,
            file: seq == 9
                ? const Attachment('f9', '项目.txt', 3, 'text/plain')
                : null,
          ),
        );
      }
      api.rows.first.addAll(
        summary(
          membership: 'm1',
          latest: rows.length,
          unread: 81,
          last: rows.last,
        ),
      );
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      expect(chat.active!.oldest, greaterThan(9));
      await tester.tap(find.byTooltip('群聊信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('群文件'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('项目.txt'),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('转发'), findsOneWidget);
      await tester.tap(find.text('定位到消息'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupFiles), findsNothing);
      expect(find.byType(TrPanelDialog), findsNothing);
      expect(find.byKey(const ValueKey('msg-9')).hitTestable(), findsOneWidget);
      expect(find.text('有人@我'), findsOneWidget);
      final target = find.byKey(const ValueKey('msg-9'));
      final list = find
          .ancestor(of: target, matching: find.byType(CustomScrollView))
          .first;
      expect(
        tester.getCenter(target).dy,
        closeTo(tester.getCenter(list).dy, 1),
      );
      expect(chat.active!.windowEnd, 24);
      final scroll = tester.widget<CustomScrollView>(list).controller!;
      final bounds = tester.getRect(list);
      final edge = scroll.position.minScrollExtent;
      scroll.jumpTo(edge);
      await tester.pumpAndSettle();
      expect(chat.active!.windowEnd, 54);
      expect(scroll.offset, closeTo(edge, 1));
      expect(
        bounds.contains(tester.getCenter(find.byKey(const ValueKey('msg-24')))),
        isTrue,
      );
      await tester.tap(find.byTooltip('回到最新消息'));
      await tester.pumpAndSettle();
      expect(chat.active!.hasNewer, isFalse);
      expect(
        bounds.contains(tester.getCenter(find.byKey(const ValueKey('msg-88')))),
        isTrue,
      );
      expect(find.text('有人@我'), findsOneWidget);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('private cached file list locates its original message', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('tr-private-files-');
    addTearDown(() => root.deleteSync(recursive: true));
    final cache = _GalleryCache(File('${root.path}/notes.txt'), Uint8List(0));
    final chat = await workspace(tester, const Size(390, 790), cache: cache);
    final api = chat.repo.api as PreviewApi;
    final item = Message(
      'private-file',
      '2',
      '2',
      'c2',
      '',
      DateTime.now(),
      2,
      file: const Attachment('cached', 'notes.txt', 3, 'text/plain'),
    );
    api.messages['2']!.add(item);
    api.rows[1].addAll({'latestSeq': '2', 'lastMessage': item.toJson()});
    await chat.sync(full: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('林夏').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('私聊文件'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('notes.txt'));
    await tester.pumpAndSettle();
    expect(find.text('转发'), findsOneWidget);
    await tester.tap(find.text('定位到消息'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupFiles), findsNothing);
    expect(
      find.byKey(const ValueKey('private-file')).hitTestable(),
      findsOneWidget,
    );
    chat.stop();
  });

  testWidgets(
    'gallery locates the current photo after paging, including through the file grid',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 790));
      final api = chat.repo.api as PreviewApi;
      final rows = api.messages['1']!;
      for (var seq = 8; seq <= 10; seq++) {
        final photo = Attachment(
          'img$seq',
          'photo$seq.jpg',
          6 * 1024 * 1024,
          'image/jpeg',
        );
        rows.add(
          Message(
            'msg-$seq',
            '1',
            '2',
            'c$seq',
            '',
            DateTime.now(),
            seq,
            file: photo,
          ),
        );
      }
      api.rows.first.addAll(
        summary(membership: 'm1', latest: rows.length, last: rows.last),
      );
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('img10')));
      await tester.pumpAndSettle();
      final viewer = tester.widget<PageView>(
        find.descendant(
          of: find.byType(ImageGallery),
          matching: find.byType(PageView),
        ),
      );
      viewer.controller!.jumpToPage(1);
      await tester.pumpAndSettle();
      Future<void> locate(String id) async {
        await tester.tap(find.byTooltip('定位到消息'));
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(ImageGallery), findsNothing);
        expect(find.byType(GroupFiles), findsNothing);
        expect(find.byKey(ValueKey('mention-$id')), findsOneWidget);
        expect(find.byKey(ValueKey(id)).hitTestable(), findsOneWidget);
        final highlight = find.byKey(ValueKey('mention-$id'));
        final photo = find.descendant(
          of: highlight,
          matching: find.byType(Thumbnail),
        );
        expect(
          tester.getRect(highlight).bottom - tester.getRect(photo).bottom,
          greaterThanOrEqualTo(4),
        );
        await tester.pumpAndSettle();
      }

      await locate('msg-9');
      await tester.tap(find.byKey(const ValueKey('img9')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图片网格'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('msg-8')));
      await tester.pumpAndSettle();
      await locate('msg-8');
      chat.stop();
    },
  );

  testWidgets(
    'chat gallery keeps the current message while older photos load',
    (tester) async {
      final chat = await workspace(tester, const Size(480, 760));
      final t = chat.repo.rooms['1']!;
      final api = chat.repo.api as PreviewApi;
      final page = api.messages['1']!;
      final media = [
        for (final m in page)
          Message(
            m.id,
            m.roomId,
            m.sender,
            m.clientId,
            '',
            m.time,
            m.seq,
            file: Attachment('f${m.seq}', '${m.seq}.jpg', 3, 'image/jpeg'),
          ),
      ];
      api.messages['1'] = media;
      t.room.last = media.last;
      t.merge([media.last], moreBefore: true);
      openAttachment(
        tester.element(find.byType(Workspace)),
        chat,
        t,
        media.last.id,
        media.last.file!,
        showGrid: (_) {},
        locate: (_, _, _) {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      final viewer = tester.widget<PageView>(
        find.descendant(
          of: find.byType(ImageGallery),
          matching: find.byType(PageView),
        ),
      );
      expect(viewer.reverse, isTrue);
      expect(viewer.childrenDelegate.estimatedChildCount, media.length);
      expect(
        tester
            .widget<AttachmentView>(find.byType(AttachmentView).first)
            .messageId,
        media.last.id,
      );
      viewer.controller!.jumpToPage(1);
      await tester.pump();
      expect(
        tester
            .widget<AttachmentView>(find.byType(AttachmentView).first)
            .messageId,
        media[media.length - 2].id,
      );
      chat.stop();
    },
  );

  testWidgets(
    'gallery pages through file history by mouse drag and thumbnail scroll',
    (tester) async {
      final chat = await workspace(tester, const Size(480, 720));
      final t = chat.repo.rooms['1']!;
      Attachment file(int n) => Attachment('file$n', '$n.jpg', 3, 'image/jpeg');
      GroupFile item(int n) => GroupFile.fromMessage(
        Message('p$n', '1', '2', '', '', DateTime(2026), n, file: file(n)),
        'a',
      );
      var page = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: trTheme(),
          home: ImageGallery(
            chat,
            t,
            [
              for (var n = 1; n <= 3; n++)
                (messageId: 'p$n', file: file(n), seq: n),
            ],
            initialIndex: 0,
            fromFiles: true,
            showGrid: (_) {},
            locate: (_, _, _) {},
            nextFiles: () async => switch (++page) {
              1 => [item(3), item(4)],
              2 => [],
              3 => [for (var n = 5; n <= 19; n++) item(n)],
              4 => [item(20)],
              _ => null,
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      PageView viewer() => tester.widget<PageView>(find.byType(PageView));
      expect(viewer().childrenDelegate.estimatedChildCount, 4);
      expect(viewer().controller!.page, 0);
      await tester.drag(
        find.byType(PageView),
        const Offset(-340, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();
      expect(viewer().controller!.page, 1);
      expect(viewer().childrenDelegate.estimatedChildCount, 19);
      final strip = tester.widget<ListView>(find.byType(ListView)).controller!;
      await tester.drag(
        find.byType(ListView),
        const Offset(-210, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(strip.offset, greaterThan(60));
      strip.jumpTo(strip.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(viewer().childrenDelegate.estimatedChildCount, 20);
      expect(viewer().controller!.page, 1);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(PageView)),
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(viewer().controller!.page, 2);
      await tester.pump(const Duration(milliseconds: 500));
      final before = strip.offset;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(ListView)),
          scrollDelta: const Offset(0, 60),
        ),
      );
      await tester.pump();
      expect(strip.offset, greaterThan(before));
      expect(viewer().controller!.page, 2);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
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
              (
                messageId: id,
                file: Attachment(id, '$id.jpg', 3, 'image/jpeg'),
                seq: int.parse(id.split('-').last),
              ),
          ],
          initialIndex: 1,
          fromFiles: true,
          showGrid: (_) {},
          locate: (_, _, _) {},
        ),
      ),
    );
    // Revoke while the image is still loading.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('2 / 3'), findsNothing);
    expect(find.byType(Thumbnail), findsNWidgets(3));
    for (final id in ['1-1', '1-2', '1-3']) {
      final recalled = (chat.repo.api as PreviewApi).updateMessage(t.room, id);
      chat.live.onEvent('message.recalled', {
        'membershipId': t.room.membership,
        'message': recalled.toJson(),
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      if (id == '1-1') {
        expect(find.byType(Thumbnail), findsNWidgets(2));
        expect(
          tester
              .widget<AttachmentView>(find.byType(AttachmentView).first)
              .messageId,
          '1-2',
        );
      }
    }
    expect(find.text('消息已撤回'), findsOneWidget);
    expect(find.byTooltip('另存为'), findsNothing);
    chat.stop();
  });
  testWidgets(
    'a recalled reply target leaves the draft in place until the user cancels',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final original = t.messages.last;
      await tester.drag(find.text(original.text), const Offset(-92, 0));
      await tester.pumpAndSettle();
      expect(t.replying?.id, original.id);
      await tester.enterText(find.byType(TextField), '草稿内容');
      chat.live.onEvent('message.recalled', {
        'membershipId': t.room.membership,
        'message': {
          ...original.toJson(),
          'type': 'recalled',
          'changeSeq': '5',
          'recalledBy': original.sender,
          'recalledAt': DateTime.now().toUtc().toIso8601String(),
        },
      });
      await tester.pumpAndSettle();
      expect(find.text('[消息已撤回]'), findsOneWidget);
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      expect(t.draft, '草稿内容');
      expect((chat.repo.api as PreviewApi).posted, isEmpty);
      await tester.tap(find.byTooltip('取消回复'));
      await tester.pumpAndSettle();
      expect(t.replying, isNull);
      expect(t.draft, '草稿内容');
      chat.stop();
    },
  );

  testWidgets(
    'swiping squeezes the entire message row and long press replies without losing draft',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final original = t.messages.last;
      final bubble = find.text(original.text);
      final row = find.byKey(ValueKey(original.id));
      final avatar = find.descendant(
        of: row,
        matching: find.byType(PersonAvatar),
      );
      final sender = find.descendant(of: row, matching: find.text(lin.name));
      final positions = {
        for (final part in [avatar, sender, bubble])
          part: tester.getCenter(part),
      };
      final bounds = tester.getRect(row);
      final start = bounds.centerRight - const Offset(94, 0);
      expect(tester.getRect(bubble).contains(start), isFalse);
      final drag = await tester.startGesture(start);
      final width = tester.getRect(bubble).width;
      await drag.moveBy(const Offset(74, 0));
      await tester.pumpAndSettle();
      expect(find.byIcon(LucideIcons.reply), findsOneWidget);
      for (final part in positions.keys) {
        expect(
          tester.getCenter(part).dx,
          greaterThan(positions[part]!.dx + 10),
        );
      }
      expect(tester.getRect(row), bounds);
      final transform = tester.renderObject(bubble).getTransformTo(null);
      expect(transform.entry(0, 0), lessThan(1));
      await drag.up();
      await tester.pumpAndSettle();
      expect(t.replying?.id, original.id);
      expect(find.byTooltip('取消回复'), findsOneWidget);
      expect(
        tester.widget<Composer>(find.byType(Composer)).focus.hasFocus,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), '确认收到');
      await tester.tap(find.byTooltip('取消回复'));
      await tester.pumpAndSettle();
      expect(t.replying, isNull);
      expect(tester.getRect(bubble).width, width);
      expect(tester.getCenter(avatar).dx, positions[avatar]!.dx);
      expect(t.draft, '确认收到');
      await tester.drag(bubble, const Offset(28, 0));
      await tester.pumpAndSettle();
      expect(t.replying, isNull);
      await tester.longPress(bubble);
      await tester.pumpAndSettle();
      await tester.tap(find.text('回复'));
      await tester.pumpAndSettle();
      expect(t.replying?.id, original.id);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(t.messages.last.text, '确认收到');
      expect(t.messages.last.replyTo?.id, original.id);
      expect(t.replying, isNull);
      expect(find.byType(ReplyStrip), findsOneWidget);
      await tester.tap(find.byType(ReplyStrip));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(ValueKey('mention-${original.id}')), findsOneWidget);
      await tester.pumpAndSettle();
      chat.stop();
    },
    variant: TargetPlatformVariant.mobile(),
  );

  testWidgets(
    'Windows drags a text row from empty space and keeps mouse selection over text',
    (tester) async {
      final chat = await workspace(tester, const Size(1290, 900));
      chat.select('1');
      await tester.pumpAndSettle();
      final t = chat.active!;
      final m = t.messages.last;
      final row = find.byKey(ValueKey(m.id));
      final text = find.descendant(of: row, matching: find.text(m.text));
      final box = tester.getRect(text);
      final select = await tester.startGesture(
        box.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await select.moveBy(const Offset(14, 0));
      await select.moveTo(box.centerRight - const Offset(1, 0));
      await select.up();
      await tester.pumpAndSettle();
      expect(t.replying, isNull);
      final editable = tester.widget<EditableText>(
        find.descendant(of: row, matching: find.byType(EditableText)),
      );
      expect(editable.controller.selection.isCollapsed, isFalse);
      final start = tester.getRect(row).centerRight - const Offset(100, 0);
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-84, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(text).left, lessThan(box.left - 10));
      await drag.up();
      await tester.pumpAndSettle();
      expect(t.replying?.id, m.id);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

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
    'Windows image bubble exposes copy image in its right click menu',
    (tester) async {
      final chat = await workspace(tester, const Size(1040, 800));
      final api = chat.repo.api as PreviewApi;
      final rows = api.messages['1']!;
      const image = Attachment('copy-photo', 'photo.jpg', 12345, 'image/jpeg');
      rows.add(
        Message(
          'copy-row',
          '1',
          '2',
          'c8',
          '',
          DateTime.now(),
          rows.length + 1,
          file: image,
        ),
      );
      api.rows.first.addAll(
        summary(membership: 'm1', latest: rows.length, last: rows.last),
      );
      await chat.sync(full: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('copy-photo')),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('复制图片'), findsOneWidget);
      expect(find.text('复制'), findsNothing);
      expect(find.byType(ImageGallery), findsNothing);
      await tester.tap(find.text('多选'));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('select-copy-row'));
      final photo = find.byKey(const ValueKey('copy-photo'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.moveTo(tester.getCenter(row));
      await mouse.moveTo(tester.getCenter(photo));
      await tester.pumpAndSettle();
      final bounds = tester.getRect(row);
      expect(
        bounds.bottom - tester.getRect(photo).bottom,
        greaterThanOrEqualTo(4),
      );
      expect(tester.getRect(photo).top - bounds.top, greaterThanOrEqualTo(4));
      await mouse.removePointer();
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows copies the cached image or the thumbnail without fetching originals',
    (tester) async {
      final photo = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
      final cache = _GalleryCache(
        photo,
        (await tester.runAsync(photo.readAsBytes))!,
      );
      final repo = ChatRepository(
        PreviewApi(),
        me,
        Outbox(MemoryStore(), 'copy'),
        cache: cache,
      );
      final room = Timeline(Conversation.fromJson(summary()));
      repo.rooms[room.room.id] = room;
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(
        () => messenger.setMockMethodCallHandler(DesktopWindow.channel, null),
      );
      final copied = <List>[];
      messenger.setMockMethodCallHandler(DesktopWindow.channel, (call) async {
        expect(call.method, 'copyImage');
        copied.add(call.arguments as List);
        return null;
      });
      cache.missingThumbs.add('cached');
      await tester.pumpWidget(MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      for (final id in ['cached', 'uncached']) {
        final message = Message(
          'm',
          room.room.id,
          '2',
          'c',
          '',
          DateTime.now(),
          1,
          file: Attachment(id, 'photo.jpg', 8000000, 'image/jpeg'),
        );
        await tester.runAsync(
          () => copyWindowsImage(context, chat, room, message),
        );
        expect(copied.last[0].take(4), [137, 80, 78, 71]);
        expect(copied.last.sublist(1, 3), [320, 213]);
        expect(copied.last[3].length, 320 * 213 * 4);
        await tester.pump();
        expect(find.text(id == 'cached' ? '已复制原图' : '已复制缩略图'), findsOneWidget);
      }
      expect(copied, hasLength(2));
      expect(cache.requested, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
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

  testWidgets(
    'drawer keeps its position when notification settings are saved or dismissed',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 780));
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      final entry = find.text('消息通知');
      final position = tester.getCenter(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      final mode = find.byType(TrSelect<AlertMode>);
      expect(mode, findsOneWidget);
      expect(find.byType(TrSwitch), findsNWidgets(4));
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭提醒'));
      await tester.pumpAndSettle();
      expect(find.byType(TrSwitch), findsNothing);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用内横幅'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('群聊消息'));
      await tester.tap(find.text('后台保持连接'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TrButton, '保存'));
      await tester.pumpAndSettle();
      expect(chat.alerts.settings.mode, AlertMode.inApp);
      expect(chat.alerts.settings.groups, isFalse);
      expect(chat.alerts.settings.direct, isTrue);
      expect(chat.alerts.settings.background, isFalse);
      expect(tester.getCenter(entry), position);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(tester.widget<TrSelect<AlertMode>>(mode).value, AlertMode.inApp);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getCenter(entry), position);
      await tester.tap(find.text('关于'));
      await tester.pumpAndSettle();
      expect(find.text('检查更新'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getCenter(entry), position);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('收起账号菜单'), findsNothing);
    },
  );

  testWidgets(
    'theme choices live in appearance settings and follow system changes',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 780));
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      for (final mode in [ThemeMode.dark, ThemeMode.system]) {
        expect(find.byTooltip('收起账号菜单'), findsOneWidget);
        expect(find.text('跟随系统'), findsNothing);
        expect(find.text('自定义预设'), findsNothing);
        expect(find.text('通用设置'), findsOneWidget);
        await tester.tap(find.text('外观设置'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(mode == ThemeMode.dark ? '深色' : '跟随系统'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(chat.appearance.mode, mode);
        expect(
          tester.element(find.byType(Workspace)).ui.dark,
          mode == ThemeMode.dark,
        );
      }
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(Workspace)).ui.dark, isTrue);
      final saved = Appearance(chat.repo.outbox);
      await saved.restore();
      expect(saved.mode, ThemeMode.system);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('both sides have bubbles and custom colors persist per account', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.byTooltip('账号与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观设置'));
    await tester.pumpAndSettle();
    expect(find.byType(TextBubble), findsNWidgets(2));
    await tester.tap(find.text('对方气泡'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump();
    await tester.tap(find.text('应用颜色'));
    await tester.pumpAndSettle();
    expect(find.text('#123456'), findsOneWidget);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(find.text('#123456'), findsNothing);
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起账号菜单'));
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
    expect(saved.mode, ThemeMode.light);
    expect(saved.colors['light.other'], 0xff123456);
    final other = Appearance(Outbox(chat.repo.outbox.store, 'second'));
    await other.restore();
    expect(other.colors, isEmpty);
  });
  testWidgets(
    'Windows remembers close preferences only when checked and honors them on restart',
    (tester) async {
      const channel = DesktopWindow.channel;
      final messenger = tester.binding.defaultBinaryMessenger;
      final actions = <String>[];
      var close = 'ask';
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'focused') return true;
        if (call.method == 'maximized') return false;
        if (call.method == 'windowPreferences') return {'close': close};
        if (call.method == 'setCloseAction') {
          close = call.arguments as String;
          return null;
        }
        actions.add(call.method);
        return call.method == 'hide' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> start() async {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: trTheme(),
            builder: (_, child) => DesktopWindow(child!, navigator: navigator),
            home: const Scaffold(body: Text('TR Chat')),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> requestClose() async {
        for (var i = 0; i < 2; i++) {
          messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(const MethodCall('requestClose')),
            null,
          );
        }
        await tester.pumpAndSettle();
      }

      await start();
      for (final label in ['收起到托盘', '直接退出']) {
        await requestClose();
        expect(find.byType(WindowCloseDialog), findsOneWidget);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.byType(WindowCloseDialog), findsNothing);
        expect(close, 'ask');
      }
      await requestClose();
      await tester.tap(find.text('记住我的选择'));
      await tester.tap(
        find.descendant(
          of: find.byType(WindowCloseDialog),
          matching: find.byTooltip('关闭'),
        ),
      );
      await tester.pumpAndSettle();
      expect(close, 'ask');
      for (final (label, action) in [('收起到托盘', 'tray'), ('直接退出', 'quit')]) {
        await requestClose();
        await tester.tap(find.text('记住我的选择'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(close, action);
        await start();
        await requestClose();
        expect(find.byType(WindowCloseDialog), findsNothing);
        await WindowPreferences.setClose(WindowCloseAction.ask);
      }
      expect(actions, ['hide', 'quit', 'hide', 'hide', 'quit', 'quit']);
    },
  );

  testWidgets(
    'Windows general settings restore independent close and minimize choices',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final prefs = <String, Object>{'close': 'ask', 'minimizeToTray': false};
      addTearDown(
        () => messenger.setMockMethodCallHandler(DesktopWindow.channel, null),
      );
      messenger.setMockMethodCallHandler(DesktopWindow.channel, (call) async {
        if (call.method == 'windowPreferences') return prefs;
        if (call.method == 'setCloseAction') prefs['close'] = call.arguments;
        if (call.method == 'setMinimizeToTray') {
          prefs['minimizeToTray'] = call.arguments;
        }
        return null;
      });
      final chat = await workspace(tester, const Size(1000, 800));
      await tester.tap(find.byTooltip('账号与外观'));
      await tester.pumpAndSettle();
      Future<void> open() async {
        expect(find.byTooltip('收起账号菜单'), findsOneWidget);
        await tester.tap(find.text('通用设置'));
        await tester.pumpAndSettle();
      }

      List<int> selected() => tester
          .widgetList<TrTabs>(find.byType(TrTabs))
          .map((tabs) => tabs.selected)
          .toList();
      await open();
      expect(selected(), [0, 0]);
      await tester.tap(find.text('直接退出'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收起到托盘').last);
      await tester.pumpAndSettle();
      expect(prefs, {'close': 'quit', 'minimizeToTray': true});
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open();
      expect(selected(), [2, 1]);
      await tester.tap(find.text('每次询问'));
      await tester.pumpAndSettle();
      expect(prefs['close'], 'ask');
      expect(selected(), [0, 1]);
      await tester.tap(find.text('最小化到任务栏'));
      await tester.pumpAndSettle();
      expect(prefs['minimizeToTray'], isFalse);
      expect(selected(), [0, 0]);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('window caption controls call their respective actions', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => Overlay.wrap(
          child: TrWindowFrame(
            title: 'TR Chat',
            isMaximized: false,
            onToggleMaximize: () => actions.add('toggle'),
            onMinimize: () => actions.add('minimize'),
            onClose: () => actions.add('close'),
            child: child!,
          ),
        ),
        home: const Scaffold(body: Text('content')),
      ),
    );
    for (final label in ['最小化', '最大化', '关闭']) {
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
    for (final label in ['最小化', '最大化', '还原', '关闭']) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => Overlay.wrap(
            child: TrWindowFrame(
              title: 'TR Chat',
              isMaximized: label == '还原',
              onToggleMaximize: () {},
              onMinimize: () {},
              onClose: () {},
              child: child!,
            ),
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
      'real conversation opens inside the card over 400 ms at width $width',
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
        await tester.pump(const Duration(milliseconds: 120));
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
        await tester.pump(const Duration(milliseconds: 120));
        final middle = tester.getRect(frame);
        await tester.pump(const Duration(milliseconds: 120));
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
        await tester.pump(const Duration(milliseconds: 40));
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
    await tester.pump(const Duration(milliseconds: 320));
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
    await tester.pump(const Duration(milliseconds: 120));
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
        matching: find.byType(TrPresenceDot),
      );
      void check(bool online) {
        expect(dots, findsWidgets);
        expect(
          tester
              .widgetList<TrPresenceDot>(dots)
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
    'member details open a zoomable avatar even if the private chat lacks it',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      final api = chat.repo.api as PreviewApi;
      const url = '/api/v1/users/2/avatar?v=14';
      final bytes = await tester.runAsync(
        () =>
            File('tool/media/flutter_assets/preview/gecko-320-213.jpg')
                .readAsBytes(),
      );
      api.files.avatars[url] = bytes!;
      final context = tester.element(find.byType(Workspace));
      UserDetails.show(context, chat, const Person('2', '林夏', 'member', url));
      // The dialog avatar keeps TrImage's spinner until the codec frame
      // arrives on real async, so the tree never goes idle; advance the route
      // transitions with fixed pumps instead of pumpAndSettle.
      final avatarTap = find.bySemanticsLabel('查看用户头像');
      for (var i = 0; i < 8 && avatarTap.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(avatarTap);
      final zoom = find.byType(ZoomImage);
      for (var i = 0; i < 14 && zoom.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('用户头像'), findsOneWidget);
      expect(zoom, findsOneWidget);
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('用户详情'), findsOneWidget);
    },
  );

  testWidgets('in-app reminders reserve a row without covering the composer', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 820));
    chat.select('1');
    await tester.pumpAndSettle();
    final input = find.byType(TextField).last;
    final before = tester.getRect(input);
    chat.alerts.banner = const MessageAlert('TR Chat', '你有一条新消息', 'target');
    chat.alerts.open('invalid');
    await tester.pump();
    expect(tester.getRect(input), before);
    expect(
      tester.getBottomLeft(find.byType(MessageBanner)).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ChatView)).dy),
    );
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.byTooltip('关闭提醒'));
    await tester.pumpAndSettle();
    expect(find.byType(MessageBanner), findsNothing);
  });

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
    'account info previews avatar removal and requires confirmation',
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
      await tester.tap(find.text('账号信息'));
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
      expect(find.text('更换头像'), findsNothing);
      expect(find.byTooltip('收起账号菜单'), findsOneWidget);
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
          theme: trTheme(),
          home: Workspace(chat, logout: () {}),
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
      expect(bounds!.take(4), [381, 0, 1030, 800]);
      final id = bounds!.last;
      await tester.enterText(find.byType(TextField).last, '草稿');
      await hover(id, false);
      expect(find.byTooltip('选择文件'), findsNothing);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(find.text('松开预览发给「设计小组」的附件'), findsOneWidget);
      await hover(id, true);
      expect(find.text('已预选原图上传'), findsOneWidget);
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
      expect(find.text('松开预览发给「林夏」的附件'), findsOneWidget);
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
      expect(tester.widget<Switch>(originalUploadSwitch()).value, isFalse);
      await tester.tap(find.text('原图上传'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(originalUploadSwitch()).value, isTrue);
      expect(find.text('保留原始格式和画质'), findsOneWidget);
      await tester.tap(originalUploadSwitch());
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(originalUploadSwitch()).value, isFalse);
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
    'Windows paste confirms mixed files, original images and screenshots without losing text',
    (tester) async {
      final chat = await workspace(tester, const Size(650, 760));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final root = Directory.systemTemp.createTempSync('tr-paste-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => root.path,
      );
      final photo = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
      final files = [
        photo.copySync('${root.path}/一.jpg').path,
        (File('${root.path}/文档.txt')..writeAsStringSync('文档')).path,
        photo.copySync('${root.path}/二.JPG').path,
      ];
      Object? images;
      addTearDown(() {
        messenger.setMockMethodCallHandler(DesktopWindow.channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
      });
      messenger.setMockMethodCallHandler(DesktopWindow.channel, (call) async {
        expect(call.method, 'clipboardImages');
        return images;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': '文字'};
        if (call.method == 'Clipboard.hasStrings') {
          return {'value': images == null};
        }
        return null;
      });
      Future<void> paste() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }

      await tester.enterText(find.byType(TextField), '草稿');
      await paste();
      await tester.pump();
      expect(chat.active!.draft, '草稿文字');
      final api = chat.repo.api as PreviewApi;
      final first = chat.active!.messages.length;
      images = files;
      await paste();
      await waitForConfirmation(tester, 3);
      expect(find.text('文档.txt'), findsOneWidget);
      expect(api.posted, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(api.posted, isEmpty);
      images = [files.first, files.last];
      await tester.tap(find.byType(TextField));
      await paste();
      await waitForConfirmation(tester, 2);
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
        findsNWidgets(2),
      );
      await tester.tap(find.text('原图上传'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认发送（2）'));
      for (var i = 0; i < 200 && api.posted.length < 2; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
      }
      await tester.pumpAndSettle();
      expect(chat.active!.messages.skip(first).map((m) => m.file!.name), [
        '一.jpg',
        '二.JPG',
      ]);
      for (final message in chat.active!.messages.skip(first)) {
        final uploaded = api.files.paths[message.file!.id]!;
        expect(uploaded.readAsBytesSync(), photo.readAsBytesSync());
      }
      expect(chat.active!.draft, '草稿文字');
      expect(find.text('发送附件'), findsNothing);
      images = File('android/app/src/main/res/mipmap-mdpi/ic_launcher.png')
          .readAsBytesSync();
      await tester.tap(
        find.byType(TextField),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('粘贴'));
      await waitForConfirmation(tester, 1);
      await tester.tap(find.text('确认发送（1）'));
      for (var i = 0; i < 200 && api.posted.length < 3; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.posted, hasLength(3));
      expect(chat.active!.messages.last.file!.name, matches(r'^截图-\d+\.webp$'));
      expect(chat.active!.draft, '草稿文字');
      expect(
        root.listSync().where((e) => e.path.contains('tr-attachment-')),
        isEmpty,
      );
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows pasted screenshot is temporary and removed even on failure',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final bytes = File('android/app/src/main/res/mipmap-mdpi/ic_launcher.png')
          .readAsBytesSync();
      addTearDown(() {
        messenger.setMockMethodCallHandler(DesktopWindow.channel, null);
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
      });
      final root = Directory.systemTemp.createTempSync('tr-clipboard-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      messenger.setMockMethodCallHandler(
        DesktopWindow.channel,
        (_) async => bytes,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => root.path,
      );
      await tester.runAsync(() async {
        await expectLater(
          pasteWindowsFiles((paths) async {
            expect(await File(paths.single).readAsBytes(), bytes);
            throw StateError('send failed');
          }),
          throwsStateError,
        );
        expect(root.listSync(), isEmpty);
      });
    },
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
      final image = File('tool/media/flutter_assets/preview/gecko-320-213.jpg');
      final response = messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('drop', [
            target,
            true,
            [files.first.path, image.path, root.path, files.last.path],
          ]),
        ),
        null,
      );
      await waitForConfirmation(tester, 3);
      expect(api.posted, isEmpty);
      expect(tester.widget<Switch>(originalUploadSwitch()).value, isTrue);
      expect(find.text('gecko-320-213.jpg'), findsOneWidget);
      await tester.tap(find.text('确认发送（3）'));
      // Each send awaits a real file copy and a fake-clock outbox write.
      for (var i = 0; i < 200 && api.posted.length < 3; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(chat.active!.messages.skip(first).map((m) => m.file!.name), [
        '一 份.txt',
        'gecko-320-213.jpg',
        'two.txt',
      ]);
      expect(chat.active!.draft, '保留草稿');
      expect(find.text('暂不支持发送文件夹，请选择文件'), findsOneWidget);
      expect(files.first.readAsStringSync(), '一 份.txt');
      expect(files.last.readAsStringSync(), 'two.txt');
      channel.codec.decodeEnvelope((await response)!);
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'sending consecutive messages keeps the same row height on acknowledgement',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 780));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final t = chat.active!;
      final now = DateTime.now();
      for (final seq in [8, 9]) {
        final id = 'message-$seq';
        final client = 'client-$seq';
        t.pending.add(Outgoing('1', t.room.membership, client, '内容', now));
        tester.element(find.byType(ChatView)).markNeedsBuild();
        await tester.pumpAndSettle();
        final before = tester.getRect(find.byKey(ValueKey(client)));
        t.pending.clear();
        t.merge([Message(id, '1', me.id, client, '内容', now, seq)]);
        tester.element(find.byType(ChatView)).markNeedsBuild();
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byKey(ValueKey(id))), before);
      }
      chat.stop();
    },
  );

  for (final keyboardHeight in [252.0, 402.0]) {
    testWidgets(
      'emoji first animates once to a $keyboardHeight keyboard then reuses its height',
      (tester) async {
        final chat = await workspace(tester, const Size(390, 780));
        const safe = 24.0;
        Future<void> metrics(double height) async {
          tester.view.viewPadding = const FakeViewPadding(bottom: safe);
          tester.view.padding = FakeViewPadding(bottom: height == 0 ? safe : 0);
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          await tester.pump(const Duration(milliseconds: 16));
        }

        await metrics(0);
        await tester.tap(find.text('设计小组'));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        double bottom() => tester.getBottomLeft(field).dy;
        final target = bottom() - (keyboardHeight - safe);
        await tester.tap(find.byTooltip('表情包'));
        await tester.pumpAndSettle();
        final start = bottom();
        expect((target - start).abs(), greaterThan(20));
        await tester.tap(find.byTooltip('切换到键盘'));
        await tester.pump();
        expect(bottom(), closeTo(start, .1));

        // Each intermediate position must move towards the keyboard, never
        // drop below it and bounce back, even when only a few insets arrive.
        final positions = <double>[start];
        for (final height in [60.0, 157.0, keyboardHeight]) {
          await metrics(height);
          positions.add(bottom());
        }
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          positions.add(bottom());
        }
        final progress = positions.map((y) => (y - start) / (target - start));
        expect(progress, orderedEquals(progress.toList()..sort()));
        expect(
          progress.where((v) => v > .01 && v < .99).length,
          greaterThan(2),
        );
        expect(bottom(), closeTo(target, .1));
        expect(find.byTooltip('收藏'), findsNothing);

        await tester.tap(find.byTooltip('表情包'));
        await tester.pump();
        for (final height in [120.0, 0.0]) {
          await metrics(height);
          expect(bottom(), closeTo(target, .1));
        }
        await tester.pumpAndSettle();
        expect(bottom(), closeTo(target, .1));
        await tester.tap(find.byTooltip('切换到键盘'));
        await tester.pump();
        await metrics(keyboardHeight);
        await tester.pumpAndSettle();
        expect(bottom(), closeTo(target, .1));
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
        chat.stop();
      },
      variant: TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'IME and emoji share the same space and sending keeps focus',
    (tester) async {
      final chat = await workspace(
        tester,
        const Size(390, 780),
        dismissOnOutsideTap: true,
      );
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      final focus = tester.widget<TextField>(field).focusNode!;
      await tester.enterText(field, '你好');
      Future<void> keyboard(double height) async {
        tester.view.viewPadding = const FakeViewPadding(bottom: 24);
        tester.view.padding = FakeViewPadding(bottom: height == 0 ? 24 : 0);
        tester.view.viewInsets = FakeViewPadding(bottom: height);
        await tester.pump(const Duration(milliseconds: 30));
      }

      await keyboard(324);
      await tester.pumpAndSettle();
      final bottom = tester.getBottomLeft(field).dy;
      void stable() =>
          expect(tester.getBottomLeft(field).dy, closeTo(bottom, 1));
      final press = await tester.startGesture(
        tester.getCenter(find.byTooltip('发送')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(focus.hasFocus, isTrue);
      await press.up();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      stable();
      final composer = find.byType(Composer);
      final singleLine = tester.getRect(composer);
      await tester.enterText(field, '第一行\n第二行\n第三行\n第四行\n第五行');
      await tester.pumpAndSettle();
      final draft = tester.getRect(composer);
      expect(draft.height, greaterThan(singleLine.height));
      await tester.tap(find.byTooltip('表情包'));
      await tester.pump();
      expect(tester.getRect(composer), draft);
      for (final inset in [280.0, 175.0, 80.0, 0.0]) {
        await keyboard(inset);
        expect(tester.getRect(composer), draft);
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(composer), draft);
      await tester.tap(find.byTooltip('切换到键盘'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 95));
      expect(tester.getRect(composer), draft);
      for (final inset in [52.0, 134.0, 256.0, 324.0]) {
        await keyboard(inset);
        expect(tester.getRect(composer), draft);
      }
      await tester.pumpAndSettle();
      expect(find.byTooltip('收藏'), findsNothing);
      expect(tester.getRect(composer), draft);
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final sending = tester.getRect(composer);
      expect(sending.bottom, closeTo(singleLine.bottom, .1));
      expect(sending.height, greaterThan(singleLine.height));
      expect(sending.height, lessThan(draft.height));
      await tester.pumpAndSettle();
      expect(tester.getRect(composer), singleLine);
      expect(focus.hasFocus, isTrue);
      stable();
      await tester.tapAt(const Offset(16, 160));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      chat.stop();
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'emoji panel replaces keyboard, preserves caret and draft',
    (tester) async {
      final chat = await workspace(tester, const Size(360, 690));
      await tester.tap(find.text('设计小组'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      final before = tester.getCenter(field);
      expect(
        tester.getCenter(find.byTooltip('表情包')).dx,
        lessThan(tester.getCenter(find.byTooltip(RegExp('选择文件|发送附件'))).dx),
      );
      await tester.enterText(field, '甲乙');
      final controller = tester.widget<TextField>(field).controller!;
      controller.selection = const TextSelection.collapsed(offset: 1);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.byTooltip('表情包'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.getCenter(field).dy, lessThan(before.dy));
      expect(find.byTooltip('Emoji'), findsOneWidget);
      expect(find.byTooltip('收藏'), findsOneWidget);
      await tester.tap(find.text('😀'));
      await tester.pumpAndSettle();
      expect(chat.active!.draft, '甲😀乙');
      await tester.tap(find.byTooltip('退格'));
      await tester.pumpAndSettle();
      expect(chat.active!.draft, '甲乙');
      await tester.tap(find.text('😃'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到键盘'));
      await tester.pump();
      // No software keyboard metrics are reported for a hardware keyboard.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(controller.selection.extentOffset, 3);
      expect(controller.text, '甲😃乙');
      expect(find.byTooltip('收藏'), findsNothing);
      chat.stop();
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
    }),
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
      expect(find.text('用户详情'), findsOneWidget);
      await tester.tap(find.text('进入私聊'));
      await tester.pumpAndSettle();
      expect(chat.active!.room.group, isFalse);
      expect(chat.active!.room.title, '林夏');
      await tester.tap(find.byTooltip('用户详情'));
      await tester.pumpAndSettle();
      expect(find.text('返回私聊'), findsOneWidget);
      chat.stop();
    },
  );

  testWidgets('avatar right click opens a mention menu', (tester) async {
    final chat = await workspace(tester, const Size(375, 760));
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    final avatar = find.byType(PersonAvatar).first;
    await tester.tap(
      avatar,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('@林夏'), findsOneWidget);
    await tester.tap(find.text('@林夏'));
    await tester.pumpAndSettle();
    expect(chat.active!.draft, '@林夏 ');
    chat.stop();
  });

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
    expect(find.widgetWithText(TrRow, '林夏'), findsNothing);
    await tester.tap(find.widgetWithText(TrRow, '周航'));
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
    await tester.tap(find.byTooltip('收件箱'));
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
    'chat viewport scales large media and gently raises the long edge of tiny images',
    (tester) async {
      Future<Size> measure(Size viewport, Size natural) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: MessageViewport(
                viewport,
                child: MediaBubble(
                  video: false,
                  child: SizedBox.fromSize(size: natural),
                ),
              ),
            ),
          ),
        );
        return tester.getSize(find.byType(MediaBubble));
      }

      const narrow = Size(320, 630), wide = Size(760, 900);
      const small = Size(32, 16);
      expect(await measure(narrow, small), const Size(80, 40));
      expect(await measure(wide, small), const Size(116, 58));
      expect(await measure(narrow, const Size(132, 110)), const Size(132, 110));
      for (final area in [narrow, wide]) {
        for (final ratio in [1.0, 1.7, .35]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: MessageViewport(
                  area,
                  child: MediaBubble(
                    video: false,
                    child: AspectRatio(aspectRatio: ratio),
                  ),
                ),
              ),
            ),
          );
          final size = tester.getSize(find.byType(MediaBubble));
          expect(size.aspectRatio, closeTo(ratio, .001));
          expect(size.width, lessThanOrEqualTo(area == narrow ? 196 : 416));
          expect(size.height, lessThanOrEqualTo(area == narrow ? 248 : 464));
          if (ratio == 1 && area == wide) expect(size.width, greaterThan(360));
        }
      }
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

  testWidgets(
    'a covered or unfocused conversation never sends a read receipt',
    (tester) async {
      final chat = await workspace(tester, const Size(1024, 768));
      chat.select('2');
      await tester.pumpAndSettle();
      final t = chat.active!;
      chat.visibility(false);
      await tester.pump(const Duration(seconds: 1));
      expect(t.room.unread, 1);
      await tester.tap(find.byTooltip('收件箱'));
      await tester.pumpAndSettle();
      chat.visibility(true);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(t.room.unread, 1);
      expect(chat.viewing, isNull);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      expect(t.room.unread, 0);
      chat.stop();
    },
  );

  testWidgets(
    'private chats validate an ID and group invitations can use an existing friend',
    (tester) async {
      final chat = await workspace(tester, const Size(390, 820));
      await tester.tap(find.byTooltip('新建会话'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '对方的用户 ID'), 'abc');
      await tester.tap(find.text('查找用户'));
      await tester.pumpAndSettle();
      expect(find.text('请填写有效的数字用户 ID'), findsOneWidget);
      final field = find.widgetWithText(TextField, '对方的用户 ID');
      await tester.enterText(field, '2');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('用户 ID  2'), findsOneWidget);
      expect(find.text('打开私聊'), findsOneWidget);
      expect(chat.active, isNull);
      await tester.enterText(field, '1');
      await tester.pump();
      expect(find.text('打开私聊'), findsNothing);
      expect(find.text('用户 ID  2'), findsNothing);
      expect(find.text('查找用户'), findsOneWidget);
      await tester.tap(find.text('群聊').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从好友中选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('用户 ID  2'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, '林夏'), findsOneWidget);
      chat.stop();
    },
  );

  testWidgets('finding a user only sends a request after confirmation', (
    tester,
  ) async {
    final chat = await workspace(tester, const Size(390, 820));
    final api = chat.repo.api as PreviewApi;
    api.rows.removeWhere((r) => r['peer']?['userId'] == '2');
    await chat.sync(full: true);
    await tester.pumpAndSettle();
    Future<void> search() async {
      await tester.tap(find.byTooltip('新建会话'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '对方的用户 ID'), '2');
      await tester.tap(find.text('查找用户'));
      await tester.pumpAndSettle();
    }

    await search();
    expect(find.text('用户 ID  2'), findsOneWidget);
    expect(chat.sentInvitations, isEmpty);
    await tester.tap(find.text('发起私聊'));
    await tester.pumpAndSettle();
    expect(chat.sentInvitations.values, ['2']);
    await search();
    expect(find.text('已提交私聊申请，等待对方确认'), findsOneWidget);
    expect(find.text('发起私聊'), findsNothing);
    chat.stop();
  });

  testWidgets(
    'Windows selection slides in without replacing rows and allows drag selection',
    (tester) async {
      final chat = await workspace(tester, const Size(1120, 920));
      expect(
        tester.getSize(find.byType(SlidingSidebar)).width,
        closeTo(381, .01),
      );
      chat.select('1');
      await tester.pumpAndSettle();
      final items = chat.active!.messages;
      final last = find.byKey(ValueKey(items.last.id));
      final element = tester.element(last);
      await tester.tapAt(
        tester.getCenter(
          find.descendant(of: last, matching: find.byType(BubblePress)),
        ),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('多选'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final selectedRow = find.byKey(ValueKey('select-${items.first.id}'));
      final selectionSurface = tester.widget<Material>(
        find.descendant(of: selectedRow, matching: find.byType(Material)).first,
      );
      expect(selectionSurface.color, Colors.transparent);
      expect(selectionSurface.clipBehavior, Clip.none);
      final middle = tester.getCenter(find.byType(Checkbox).first).dx;
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byType(Checkbox).first).dx,
        greaterThan(middle),
      );
      expect(tester.element(last), same(element));
      final start = tester.getCenter(find.byKey(ValueKey(items.first.id)));
      final end = tester.getCenter(find.byKey(ValueKey(items[1].id)));
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(30, 2));
      await gesture.moveTo(end + const Offset(75, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('message-marquee')), findsOneWidget);
      expect(find.text('已选 3 条'), findsOneWidget);
      await gesture.moveTo(start + const Offset(75, 0));
      await tester.pump();
      expect(find.text('已选 2 条'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-marquee')), findsNothing);
      await tester.tap(find.byTooltip('取消多选'));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
      expect(tester.element(last), same(element));
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'photo taps toggle controls and black margins close only on tap',
    (tester) async {
      var closed = 0, toggled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GestureDetector(
            onTap: () => toggled++,
            child: ZoomImage(
              onZoom: (_) {},
              onBackgroundTap: () => closed++,
              child: const SizedBox(
                width: 300,
                height: 150,
                child: ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ),
      );
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(toggled, 1);
      expect(closed, 0);
      await tester.dragFrom(const Offset(80, 130), const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(closed, 0);
      await tester.tapAt(const Offset(80, 130));
      await tester.pumpAndSettle();
      expect(toggled, 1);
      expect(closed, 1);
    },
  );

  testWidgets(
    'multiple messages forward in chronological order and recall together',
    (tester) async {
      final chat = await workspace(tester, const Size(400, 860));
      chat.select('1');
      await tester.pumpAndSettle();
      final source = chat.active!;
      final mine = source.messages
          .where((m) => m.sender == chat.me.id)
          .toList();
      expect(mine, hasLength(2));
      expect(
        tester
            .widgetList<ChatAvatar>(find.byType(ChatAvatar))
            .where((a) => a.userId == chat.me.id),
        isNotEmpty,
      );
      Future<void> selectBoth() async {
        final original = tester.getRect(find.byType(Composer));
        await tester.longPress(
          find.descendant(
            of: find.byType(BubblePress),
            matching: find.text(mine.last.text),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('多选'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(mine.first.text), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.text('已选 2 条'), findsOneWidget);
        expect(tester.getRect(find.byType(SelectionBar)), original);
        final selected = tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .where((e) => e.value!);
        expect(selected, hasLength(2));
        expect(selected.every((e) => e.shape is CircleBorder), isTrue);
        for (final box in selected) {
          final materials = tester.widgetList<Material>(
            find.ancestor(
              of: find.byWidget(box),
              matching: find.byType(Material),
            ),
          );
          expect(materials.first.color, Colors.transparent);
          expect(materials.first.clipBehavior, Clip.none);
        }
      }

      await selectBoth();
      await tester.tap(find.text('转发'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(RecipientPicker),
          matching: find.byType(TextField),
        ),
        '林夏',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(RecipientTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '发送'));
      await tester.pumpAndSettle();
      expect(
        (chat.repo.api as PreviewApi).messages['2']!.skip(1).map((m) => m.text),
        mine.map((m) => m.text),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await selectBoth();
      await tester.tap(find.text('撤回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认撤回'));
      await tester.pumpAndSettle();
      expect(find.text('你撤回了一条消息'), findsNWidgets(2));
      chat.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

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
      expect(
        tester.getSize(find.byType(SlidingSidebar)).width,
        closeTo(336, .01),
      );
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
