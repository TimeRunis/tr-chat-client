import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';
import 'package:tr_chat/features/groups/group_files.dart';
import 'package:tr_chat/ui/file_list_row.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'support/fixtures.dart';

class _FilesApi extends PreviewApi {
  @override
  ({Uri uri, Map<String, String> headers}) playback(Attachment file) => (
    uri: Uri.parse('https://example.invalid/video'),
    headers: <String, String>{},
  );
}

class _Paged extends ChatController {
  _Paged(ChatRepository repo) : super(repo, () {});
  final cursors = <String?>[];

  @override
  Future<GroupFilePage> groupFiles(
    Timeline t,
    FileCategory category,
    String? cursor,
  ) async {
    cursors.add(cursor);
    if (cursor == null) return (items: <GroupFile>[], next: 'first');
    final id = cursor == 'first' ? 1 : 51;
    final media = switch (category) {
      FileCategory.image => 'image/png',
      FileCategory.video => 'video/mp4',
      _ => 'application/pdf',
    };
    return (
      items: [
        for (var i = id; i < id + (id == 1 ? 50 : 1); i++)
          GroupFile.fromJson({
            'conversationId': t.room.id,
            'messageId': '$i',
            'seq': '$i',
            'senderName': '林夏',
            'createdAt': '2026-12-01T00:00:00Z',
            'file': Attachment(
              '$i',
              '条目 $i',
              200,
              media,
              isInvalid: true,
            ).toJson(),
          }),
      ],
      next: 'last',
    );
  }
}

void main() {
  for (final category in FileCategory.values) {
    testWidgets(
      'scroll loads more ${category.name} files once, including after empty pages',
      (tester) async {
        final api = _FilesApi()..populate();
        final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'scroll'));
        await repo.refresh();
        final chat = _Paged(repo);
        addTearDown(chat.dispose);
        final room = repo.rooms.values.firstWhere(
          (t) =>
              t.room.group ==
              (category == FileCategory.all || category == FileCategory.video),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: trTheme(),
            home: TrAdaptiveScope(
              spacingScale: 1.25,
              child: GroupFiles(
                chat,
                room,
                initialCategory: category,
                locate: (_, _, _) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(chat.cursors, [null, 'first']);
        expect(find.text('加载更多'), findsNothing);
        expect(find.byType(Divider), findsNothing);
        final tabs = tester.getRect(find.byType(TrTabs));
        final first = tester.getRect(find.byKey(const ValueKey('1')));
        expect(first.top - tabs.bottom, closeTo(12 * 1.25, .01));
        expect(first.left, closeTo(tabs.left, .01));
        if (category == FileCategory.image) {
          await tester.tap(find.byTooltip('切换为列表'));
          await tester.pumpAndSettle();
        }
        if (category != FileCategory.video) {
          final rows = find.byType(FileListRow);
          final one = tester.getRect(rows.first);
          final two = tester.getRect(rows.at(1));
          expect(one.top - tabs.bottom, closeTo(12 * 1.25, .01));
          expect(two.top - one.bottom, closeTo(12 * 1.25, .01));
          expect(one.right, closeTo(tabs.right, .01));
        }
        final view = tester.widget<CustomScrollView>(
          find.byType(CustomScrollView),
        );
        view.controller!.jumpTo(view.controller!.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(chat.cursors, [null, 'first', 'last']);
        chat.stop();
      },
    );
  }
}
