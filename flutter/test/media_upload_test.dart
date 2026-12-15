import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/file_api.dart';
import 'package:tr_chat/data/local_files.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/features/chat/thumbnail.dart';
import 'package:tr_chat/features/conversations/workspace.dart';
import 'package:tr_chat/ui/file_card.dart';
import 'package:tr_chat/ui/media_bubble.dart';
import 'package:tr_chat/ui/theme.dart';

import 'support/fixtures.dart';

class _Files extends PreviewFiles {
  final uploaded = Completer<void>();
  final attempts = <String>[];
  late void Function(double) report;
  late CancelToken current;

  @override
  Future<UploadStatus> upload(
    Outgoing item, {
    required bool check,
    required CancelToken token,
    required void Function(double) progress,
  }) async {
    final file = item.file!;
    attempts.add(file.name);
    current = token;
    report = progress;
    await Future.any([uploaded.future, token.whenCancel]);
    if (token.isCancelled) throw const ChatError('上传已取消', 499);
    final mime = file.category == FileCategory.video
        ? 'video/mp4'
        : 'image/jpeg';
    metadata[file.uploadId] = Attachment(
      file.uploadId,
      file.name,
      file.size,
      mime,
    );
    return (state: 'ready', fileId: file.uploadId, retryAfter: null);
  }

  @override
  Future<Uint8List> thumbnail(String id, CancelToken cancel) =>
      throw StateError('A sent bubble should reuse the local thumbnail');
}

class _Api extends PreviewApi {
  final _local = _Files();
  @override
  _Files get files => _local;
  final sent = Completer<void>();
  @override
  Future<Message> send(Outgoing item) async {
    await sent.future;
    return super.send(item);
  }
}

void main() {
  late ChatController chat;
  late _Api api;
  late Uint8List bytes;
  final bubble = find.byType(MediaUploadBubble);
  final ring = find.descendant(
    of: bubble,
    matching: find.byType(CircularProgressIndicator),
  );
  final cancel = find.byTooltip('取消上传');
  final mask = find.descendant(
    of: find.byType(MediaBubble),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is ColoredBox && widget.color == MediaUploadBubble.maskColor,
    ),
  );
  PendingFile media(String name) =>
      PendingFile('unused', name, 300, name)..thumbnail = bytes;
  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 840);
    addTearDown(tester.view.reset);
    api = _Api()..populate();
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'upload'));
    await repo.refresh();
    chat = ChatController(repo, () {});
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(false).theme,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        home: Workspace(chat, logout: () {}, onTheme: (_) {}),
      ),
    );
    await tester.tap(find.text('设计小组'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      bytes = await File('tool/media/flutter_assets/preview/gecko-320-213.jpg')
          .readAsBytes();
      await precacheImage(
        MemoryImage(bytes),
        tester.element(find.byType(Workspace)),
      );
    });
  }

  for (final name in ['photo.webp', 'video.MP4']) {
    testWidgets('$name keeps local frame through upload and acknowledgement', (
      tester,
    ) async {
      await open(tester);
      final file = media(name);
      final delivery = chat.sendFile(chat.active!, file);
      await tester.pump();
      api.files.report(.42);
      await tester.pump();
      expect(find.byType(FileCard), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(LocalMediaThumbnail), findsOneWidget);
      expect(mask, findsOneWidget);
      expect(
        find.descendant(of: bubble, matching: find.byType(ColorFiltered)),
        findsNothing,
      );
      expect(tester.getRect(mask), tester.getRect(bubble));
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      expect(tester.widget<CircularProgressIndicator>(ring).value, .42);
      expect(tester.getCenter(ring), tester.getCenter(bubble));
      expect(tester.getCenter(cancel), tester.getCenter(bubble));
      final size = tester.getSize(bubble);
      expect(size.aspectRatio, closeTo(320 / 213, .001));
      api.files.report(.82);
      await tester.pump();
      expect(tester.widget<CircularProgressIndicator>(ring).value, .82);
      api.files.uploaded.complete();
      // Flush the upload future, then render the message submission state.
      await tester.pump();
      await tester.pump();
      expect(chat.active!.pending.single.state, Delivery.sending);
      expect(cancel, findsNothing);
      expect(mask, findsOneWidget);
      expect(tester.widget<CircularProgressIndicator>(ring).value, isNull);
      api.sent.complete();
      await tester.pump();
      await delivery;
      await tester.pump();
      expect(bubble, findsNothing);
      expect(mask, findsNothing);
      expect(find.byType(Thumbnail), findsOneWidget);
      expect(tester.getSize(find.byType(MediaBubble)), size);
      expect(
        find.byIcon(Icons.play_arrow_rounded),
        file.category == FileCategory.video ? findsOneWidget : findsNothing,
      );
      expect(chat.active!.pending, isEmpty);
      chat.stop();
    });
  }

  testWidgets(
    'cancel a queued image, stop a running video and retry just the video',
    (tester) async {
      await open(tester);
      final t = chat.active!;
      final video = media('movie.mp4');
      final photo = media('image.jpg');
      final delivery = chat.sendFiles(t, [video, photo]);
      await tester.pump();
      api.files.report(.7);
      await tester.pump();
      expect(cancel, findsNWidgets(2));
      Finder stop(PendingFile f) => find.descendant(
        of: find.ancestor(of: find.byKey(ObjectKey(f)), matching: bubble),
        matching: cancel,
      );
      await tester.tap(stop(photo));
      await tester.pump();
      expect(t.pending.last.state, Delivery.failed);
      expect(api.files.current.isCancelled, isFalse);
      expect(cancel, findsOneWidget);
      await tester.tap(stop(video));
      await tester.pump();
      await delivery;
      expect(api.files.current.isCancelled, isTrue);
      expect(api.files.attempts, [video.name]);
      expect(find.text('上传已取消'), findsNWidgets(2));
      expect(bubble, findsNWidgets(2));
      expect(ring, findsNothing);
      expect(api.posted, isEmpty);
      await tester.tap(
        find.descendant(
          of: find
              .ancestor(
                of: find.byKey(ObjectKey(video)),
                matching: find.byType(Column),
              )
              .first,
          matching: find.text('重试'),
        ),
      );
      await tester.pump();
      expect(tester.widget<CircularProgressIndicator>(ring).value, 0);
      api.files.uploaded.complete();
      api.sent.complete();
      await tester.pump();
      await tester.pump();
      expect(api.files.attempts, [video.name, video.name]);
      expect(t.pending.single.file, same(photo));
      expect(api.posted, hasLength(1));
      chat.stop();
    },
  );

  testWidgets('ordinary file keeps the file card and can still cancel', (
    tester,
  ) async {
    await open(tester);
    final delivery = chat.sendFile(
      chat.active!,
      PendingFile('unused', 'doc.pdf', 312, 'pdf'),
    );
    await tester.pump();
    api.files.report(.36);
    await tester.pump();
    expect(bubble, findsNothing);
    expect(find.byType(FileCard), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .36,
    );
    await tester.tap(cancel);
    await tester.pump();
    await delivery;
    expect(api.files.current.isCancelled, isTrue);
    chat.stop();
  });
}
