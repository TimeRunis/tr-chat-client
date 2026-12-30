import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';
import 'package:tr_chat/features/chat/thumbnail.dart';
import 'package:tr_chat/ui/media_bubble.dart';
import 'package:tr_chat/ui/message_scroll.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'support/fixtures.dart';

class _Previews extends AttachmentCache {
  _Previews(this.bytes)
    : super.forCleanup(Directory.systemTemp.createTempSync('tr-preview-'));
  final Uint8List bytes;
  int reads = 0;

  @override
  Future<Uint8List> thumbnail(Conversation room, Attachment file) async {
    reads++;
    return Uint8List.fromList(bytes);
  }
}

void main() {
  for (final video in [false, true]) {
    testWidgets('a ${video ? 'video' : 'photo'} reuses the decoded preview '
        'on return and retains its geometry after eviction', (tester) async {
      final bytes = await tester.runAsync(
        File('tool/media/flutter_assets/preview/gecko-320-213.jpg').readAsBytes,
      );
      final cache = _Previews(bytes!);
      addTearDown(() => cache.root.deleteSync(recursive: true));
      final repo = ChatRepository(
        PreviewApi(),
        me,
        Outbox(MemoryStore(), 'scroll'),
        cache: cache,
      );
      final t = Timeline(Conversation.fromJson(summary()));
      repo.rooms[t.room.id] = t;
      final chat = ChatController(repo, () {});
      addTearDown(chat.dispose);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final key = GlobalKey<MessageListState>();
      const neighbour = ValueKey('next row');
      final bubble = find.byType(MediaBubble);
      final frame = find.descendant(
        of: bubble,
        matching: find.byType(RawImage),
      );
      Future<void> waitForFrame() async {
        for (var i = 0; i < 60 && frame.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(frame, findsOneWidget);
      }

      Widget list(double width) => MaterialApp(
        theme: trTheme(),
        home: MessageViewport(
          Size(width, 600),
          child: MessageList(
            key: key,
            controller: scroll,
            count: 100,
            anchorIndex: null,
            older: null,
            newer: null,
            itemBuilder: (_, i) {
              if (i != 99) {
                return SizedBox(key: i == 98 ? neighbour : null, height: 64);
              }
              return Align(
                child: Thumbnail(
                  chat,
                  t,
                  Attachment(
                    'a',
                    'preview',
                    1234,
                    video ? 'video/mp4' : 'image/jpeg',
                  ),
                  messageId: 'm',
                ),
              );
            },
          ),
        ),
      );
      Future<void> scrollAway() async {
        scroll.jumpTo(2500);
        await tester.pump();
        expect(find.byType(Thumbnail, skipOffstage: false), findsNothing);
      }

      await tester.pumpWidget(list(390));
      await waitForFrame();
      final bounds = tester.getRect(bubble);
      final next = tester.getRect(find.byKey(neighbour));
      expect(bounds.size.aspectRatio, closeTo(320 / 213, .001));
      await scrollAway();
      scroll.jumpTo(0);
      await tester.pump();
      expect(cache.reads, 1);
      expect(frame, findsOneWidget);
      expect(tester.getRect(bubble), bounds);
      expect(tester.getRect(find.byKey(neighbour)), next);

      await scrollAway();
      PaintingBinding.instance.imageCache.clear();
      scroll.jumpTo(0);
      await tester.pump();
      expect(tester.getRect(bubble), bounds);
      expect(tester.getRect(find.byKey(neighbour)), next);
      await waitForFrame();
      expect(tester.getRect(find.byKey(neighbour)), next);

      await scrollAway();
      PaintingBinding.instance.imageCache.clear();
      await tester.pumpWidget(list(760));
      scroll.jumpTo(0);
      await tester.pump();
      expect(tester.getSize(bubble), const Size(320, 213));
      await waitForFrame();
      expect(tester.getSize(bubble), const Size(320, 213));

      await scrollAway();
      final reads = cache.reads;
      await tester.runAsync(() => cache.clear({CacheKind.thumbnail}));
      scroll.jumpTo(0);
      await tester.pump();
      expect(cache.reads, reads + 1);
      await waitForFrame();
    });
  }
}
