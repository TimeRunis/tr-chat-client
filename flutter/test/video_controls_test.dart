import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/ui/video_viewer.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Player extends VideoPlayerPlatform {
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
  Future<void> setVolume(int playerId, double volume) async {}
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
  testWidgets(
    'video bars start hidden, reset on show, and disappear on tap or at 2000 ms',
    (tester) async {
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = _Player();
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
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
