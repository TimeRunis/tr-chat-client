import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/sticker_store.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';

import 'support/fixtures.dart';

import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/features/chat/sticker_panel.dart';
import 'package:tr_chat/ui/theme.dart';
import 'package:tr_chat/ui/media_tile.dart';

final icon = File('android/app/src/main/res/mipmap-mdpi/ic_launcher.png');
Json item(String id) => {
  'stickerId': id,
  'size': '${icon.lengthSync()}',
  'mediaType': 'image/png',
  'isAnimated': false,
};

class _Collection implements StickerStore {
  final removed = <String>[];
  @override
  Future<List<Sticker>> list() async =>
      ['7', '8', '9'].map((id) => Sticker.fromJson(item(id))).toList();
  @override
  Future<File> content(Sticker item) async => icon;
  @override
  Future<void> remove(Iterable<Sticker> items) async {
    removed.addAll(items.map((item) => item.id));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('failed sends survive restart and retry with the same ID without uploading or losing the draft', () async {
    final api = PreviewApi()..populate();
    final queue = Outbox(MemoryStore(), 'sticker');
    final repo = ChatRepository(api, me, queue);
    await repo.refresh();
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    final room = repo.rooms['2']!
      ..merge(api.messages['2']!)
      ..draft = '草稿';
    final sticker = Sticker.fromJson(item('7'));
    api.fail = true;
    await chat.sendSticker(room, sticker);
    final first = room.pending.single;
    expect(first.state, Delivery.failed);
    expect(first.file, isNull);
    expect(first.pendingText, '[表情]');
    expect(room.draft, '草稿');
    final restored = Outbox(queue.store, 'sticker');
    await restored.restore();
    final retry = restored.items.values.single;
    expect(retry.body, first.body);
    expect(retry.stickerId, '7');
    queue.items[retry.clientId] = retry;
    room.pending
      ..clear()
      ..add(retry);
    api.fail = false;
    await chat.deliver(room, retry);
    expect(api.posted, [first.clientId, first.clientId]);
    expect(room.pending, isEmpty);
    expect(room.messages.last.file!.isSticker, isTrue);
    expect(room.messages.last.file!.isAnimated, isFalse);
    final echoed = room.messages.last;
    chat.live.onEvent('message.created', {
      'membershipId': room.room.membership,
      'message': echoed.toJson(),
    });
    expect(
      room.messages.where((m) => m.clientId == first.clientId),
      hasLength(1),
    );
    expect(queue.items, isEmpty);
    await chat.sendSticker(room, sticker);
    expect(api.posted.last, isNot(first.clientId));
    expect(room.draft, '草稿');
  });

  testWidgets(
    'favorites send on tap, multi-select on hold and confirm before deleting',
    (tester) async {
      final store = _Collection();
      var sends = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: const Palette(false).theme,
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 252,
              child: StickerPanel(
                store: store,
                autoplay: true,
                insert: (_) {},
                backspace: () {},
                inform: fail,
                send: (sticker) {
                  expect(sticker.id, '7');
                  sends++;
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      final tiles = find.bySemanticsLabel(RegExp('收藏表情'));
      expect(tiles, findsNWidgets(3));
      final card = find.byType(MediaTile).first;
      final image = find.descendant(of: card, matching: find.byType(Image));
      expect(tester.getRect(image), tester.getRect(card));
      expect(tester.widget<Image>(image).fit, BoxFit.cover);
      await tester.tap(tiles.first);
      await tester.pumpAndSettle();
      expect(sends, 1);
      await tester.longPress(tiles.first);
      await tester.pumpAndSettle();
      await tester.tap(tiles.at(1));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MediaTile>(find.byType(MediaTile))
            .map((tile) => tile.order),
        [1, 2, 0],
      );
      await tester.tap(find.byTooltip('删除所选表情'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(store.removed, isEmpty);
      expect(find.text('删除选中的 2 个表情？'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(store.removed, ['7', '8']);
      expect(sends, 1);
      expect(tiles, findsOneWidget);
    },
  );
}
