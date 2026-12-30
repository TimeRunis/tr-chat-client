import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/timeline.dart';
import 'package:tr_chat/features/chat/thumbnail.dart';
import 'package:tr_chat/ui/media_bubble.dart';
import 'package:tr_chat/ui/video_viewer.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/fixtures.dart';

class _Player extends VideoPlayerPlatform {
  double currentVolume = 1;
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 30),
      size: const Size(320, 180),
    ),
  );
  @override
  Future<void> setVolume(int playerId, double volume) async {
    currentVolume = volume;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

void main() {
  testWidgets('a video without a poster reserves the local frame on return', (
    tester,
  ) async {
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Player();
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    const video = Attachment('clip', 'clip.mp4', 500, 'video/mp4');
    final api = PreviewApi();
    api.files.paths[video.id] = File(
      'tool/media/flutter_assets/preview/flower.mp4',
    ).absolute;
    final repo = ChatRepository(api, me, Outbox(MemoryStore(), 'poster'));
    final t = Timeline(Conversation.fromJson(summary()));
    repo.rooms[t.room.id] = t;
    final chat = ChatController(repo, () {});
    addTearDown(chat.dispose);

    final tile = MaterialApp(
      theme: trTheme(),
      home: Center(child: Thumbnail(chat, t, video, messageId: 'm')),
    );
    await tester.pumpWidget(tile);
    await tester.pumpAndSettle();
    final bubble = find.byType(MediaBubble);
    final size = tester.getSize(bubble);
    expect(size.aspectRatio, closeTo(16 / 9, .001));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(tile);
    expect(tester.getSize(bubble), size);
    await tester.pumpAndSettle();
    expect(tester.getSize(bubble), size);
  });

  testWidgets(
    'video bars start hidden, reset on show, and disappear on tap or at 2000 ms',
    (tester) async {
      final previous = VideoPlayerPlatform.instance;
      final player = _Player();
      VideoPlayerPlatform.instance = player;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoViewer(
              source: Uri.parse('https://example.invalid/video'),
              headers: const {},
              title: 'clip.mp4',
              fullscreen: false,
              onFullscreen: (_) {},
              fallback: const Text('failed'),
            ),
          ),
        ),
      );
      await tester.pump();
      void check(bool shown) {
        expect(find.text('failed'), findsNothing);
        expect(find.text('clip.mp4'), shown ? findsOneWidget : findsNothing);
        expect(find.byType(Slider), shown ? findsOneWidget : findsNothing);
      }

      Future<void> tap() async {
        await tester.tapAt(const Offset(150, 250));
        await tester.pump();
      }

      check(false);
      await tap();
      check(true);
      await tester.pump(const Duration(milliseconds: 360));
      await tap();
      check(false);
      await tap();
      await tester.pump(const Duration(milliseconds: 1999));
      check(true);
      await tester.pump(const Duration(milliseconds: 1));
      check(false);
      await tap();
      await tester.tap(find.byTooltip('调节音量'));
      await tester.pump();
      final volume = find.byKey(const ValueKey('video-volume'));
      expect(player.currentVolume, 1);
      expect(volume, findsOneWidget);
      final finger = await tester.startGesture(tester.getCenter(volume));
      await tester.pump(const Duration(seconds: 3));
      expect(volume, findsOneWidget);
      await finger.up();
      await tester.pump();
      expect(player.currentVolume, closeTo(.5, .05));
      await tester.pump(const Duration(seconds: 2));
      check(false);
      await tap();
      check(true);
      expect(volume, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
