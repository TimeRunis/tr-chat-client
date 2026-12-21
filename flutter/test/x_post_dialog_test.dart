import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/offline_download.dart';
import 'package:tr_chat/domain/timeline.dart';
import 'package:tr_chat/domain/x_post.dart';
import 'package:tr_chat/features/chat/x_post_dialog.dart';
import 'package:tr_chat/ui/theme.dart';

import 'support/fixtures.dart';

class _XPostApi extends PreviewApi {
  final submitted =
      <({String conversationId, String membershipId, String url})>[];

  @override
  Future<XPost> resolveXPost(String url) async => const XPost('', [
    XPostMedia(
      type: 'video',
      url: 'https://media.example.test/post.mp4',
      previewImageUrl: '',
      previewProxyUrl: '',
    ),
  ]);

  @override
  Future<OfflineDownload> createOfflineDownload(
    Conversation room,
    String url, {
    String? name,
  }) async {
    submitted.add((
      conversationId: room.id,
      membershipId: room.membership,
      url: url,
    ));
    return OfflineDownload.fromJson({
      'id': 'task-1',
      'conversationId': room.id,
      'state': 'queued',
    });
  }

  @override
  Future<({List<OfflineDownload> items, String? next})> offlineDownloads({
    String? before,
    int limit = 50,
  }) async => (items: const <OfflineDownload>[], next: null);
}

void main() {
  testWidgets(
    'X media is submitted to the conversation that opened the panel',
    (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _XPostApi();
      final room = Conversation.fromJson(
        summary(id: '42', membership: 'membership-42', title: '当前会话'),
      );
      final source = Timeline(room);
      final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'test'));
      repo.rooms[room.id] = source;
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: const Palette(false).theme,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => XPostDialog(chat, source),
              ),
              child: const Text('打开解析'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开解析'));
      await tester.pump();

      await tester.enterText(
        find.byType(TextField),
        'https://x.com/user/status/1',
      );
      await tester.tap(find.text('解析'));
      await tester.pump();
      await tester.pump();

      expect(find.text('将发送到「当前会话」'), findsOneWidget);
      expect(find.text('发送到当前会话（1）'), findsOneWidget);
      expect(find.text('离线下载并发送到'), findsNothing);

      await tester.tap(find.text('发送到当前会话（1）'));
      for (var i = 0; i < 8 && api.submitted.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(api.submitted, hasLength(1));
      expect(api.submitted.single.conversationId, room.id);
      expect(api.submitted.single.membershipId, room.membership);
      expect(api.submitted.single.url, 'https://media.example.test/post.mp4');
    },
  );
}
