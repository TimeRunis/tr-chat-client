import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'media_loading.dart';

/// Displays a paused frame for local media without exporting a poster file.
class LocalVideoFrame extends StatefulWidget {
  const LocalVideoFrame(
    this.uri, {
    super.key,
    required this.fallback,
    this.onAspectRatio,
  });
  final Uri uri;
  final Widget fallback;
  final ValueChanged<double>? onAspectRatio;
  @override
  State<LocalVideoFrame> createState() => _LocalVideoFrameState();
}

class _LocalVideoFrameState extends State<LocalVideoFrame> {
  late final player = VideoPlayerController.file(File.fromUri(widget.uri));
  late final initialized = player.initialize().then((_) {
    if (mounted) widget.onAspectRatio?.call(player.value.aspectRatio);
  });
  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: initialized,
    builder: (_, result) =>
        result.connectionState == ConnectionState.done && !result.hasError
        ? Center(
            widthFactor: 1,
            heightFactor: 1,
            child: AspectRatio(
              aspectRatio: player.value.aspectRatio,
              child: VideoPlayer(player),
            ),
          )
        : widget.fallback,
  );
}

class VideoViewer extends StatefulWidget {
  const VideoViewer({
    super.key,
    required this.source,
    required this.headers,
    required this.fullscreen,
    this.covered = false,
    required this.onFullscreen,
    required this.fallback,
    required this.title,
    this.save,
    this.received,
  });
  final String title;
  final VoidCallback? save;
  final int Function()? received;
  final Uri source;
  final Map<String, String> headers;
  final bool fullscreen;
  final bool covered;
  final ValueChanged<bool> onFullscreen;
  final Widget fallback;
  @override
  State<VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<VideoViewer> with WidgetsBindingObserver {
  late final player = widget.source.isScheme('file')
      ? VideoPlayerController.file(File.fromUri(widget.source))
      : VideoPlayerController.networkUrl(
          widget.source,
          httpHeaders: widget.headers,
        );

  static const _display = MethodChannel('tr_chat/display');
  bool _awake = false;

  void _syncDisplay() {
    final value = player.value;
    _keepAwake(
      widget.fullscreen &&
          !widget.covered &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          value.isPlaying &&
          !value.isCompleted &&
          !value.hasError,
    );
  }

  void _keepAwake(bool enabled) {
    if (_awake == enabled || !(Platform.isAndroid || Platform.isIOS)) return;
    _awake = enabled;
    unawaited(_display.invokeMethod<void>('keepScreenOn', enabled));
  }

  Timer? timer;
  bool visible = false, locked = false, failed = false, verticalLeft = false;
  bool volumeOpen = false;
  double brightness = 1;
  double? drag;
  String? hud;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    player.addListener(_syncDisplay);
    load();
  }

  Future<void> load() async {
    try {
      await player.initialize().timeout(const Duration(seconds: 40));
      if (!mounted ||
          widget.covered ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      await player.play();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncDisplay();
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      player.pause();
    }
  }

  @override
  void didUpdateWidget(VideoViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDisplay();
    if (widget.covered && !oldWidget.covered) {
      player.pause();
      timer?.cancel();
      visible = false;
      volumeOpen = false;
    } else if (!widget.covered && oldWidget.covered) {
      show();
    }
    if (widget.fullscreen != oldWidget.fullscreen) {
      volumeOpen = false;
      if (!widget.fullscreen) locked = false;
      systemUi(widget.fullscreen);
      show();
    }
  }

  void systemUi(bool fullscreen) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    SystemChrome.setPreferredOrientations(
      fullscreen && player.value.aspectRatio > 1
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [],
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    player.removeListener(_syncDisplay);
    _keepAwake(false);
    if (widget.fullscreen) systemUi(false);
    player.dispose();
    super.dispose();
  }

  void show() {
    timer?.cancel();
    setState(() => visible = true);
    timer = Timer(const Duration(seconds: 2), () {
      if (mounted && drag == null && hud == null) {
        hide();
      }
    });
  }

  void hide() {
    timer?.cancel();
    setState(() {
      volumeOpen = false;
      visible = false;
    });
  }

  void toggleBars() {
    if (!visible) return show();
    hide();
  }

  Widget header() => Align(
    alignment: Alignment.topCenter,
    child: ColoredBox(
      color: Colors.black54,
      child: Row(
        children: [
          button(LucideIcons.x, '关闭', () => Navigator.pop(context)),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, color: Colors.white),
            ),
          ),
          IconButton(
            tooltip: '另存为',
            color: Colors.white,
            onPressed: widget.save,
            icon: const Icon(LucideIcons.download, size: 21),
          ),
        ],
      ),
    ),
  );

  Future<void> toggle() async {
    if (locked) return;
    show();
    if (player.value.isPlaying) {
      await player.pause();
    } else {
      if (player.value.isCompleted) await player.seekTo(Duration.zero);
      if (mounted) await player.play();
    }
  }

  String stamp(double milliseconds) {
    final d = Duration(milliseconds: milliseconds.round());
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${d.inHours > 0 ? '${d.inHours}:' : ''}${pad(d.inMinutes % 60)}:${pad(d.inSeconds % 60)}';
  }

  void seek(double? ms) {
    if (ms != null) player.seekTo(Duration(milliseconds: ms.round()));
    drag = null;
    hud = null;
    show();
  }

  Widget button(IconData icon, String title, VoidCallback action) => IconButton(
    tooltip: title,
    color: Colors.white,
    onPressed: action,
    icon: Icon(icon, size: 21),
  );
  Widget controls(
    VideoPlayerValue value,
    double duration,
    double position,
  ) => Align(
    alignment: Alignment.bottomCenter,
    child: Container(
      padding: const EdgeInsets.fromLTRB(8, 28, 8, 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black87],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (volumeOpen)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                width: 238,
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.volume1,
                      color: Colors.white,
                      size: 17,
                    ),
                    Expanded(
                      child: Slider(
                        key: const ValueKey('video-volume'),
                        value: value.volume,
                        activeColor: Colors.white,
                        inactiveColor: Colors.white38,
                        semanticFormatterCallback: (v) =>
                            '音量 ${(v * 100).round()}%',
                        onChangeStart: (_) => timer?.cancel(),
                        onChanged: player.setVolume,
                        onChangeEnd: (_) => show(),
                      ),
                    ),
                    SizedBox(
                      width: 38,
                      child: Text(
                        '${(value.volume * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Slider(
            value: position,
            max: duration,
            activeColor: Colors.white,
            inactiveColor: Colors.white38,
            onChanged: (v) => setState(() => drag = v),
            onChangeEnd: seek,
          ),
          Row(
            children: [
              button(
                value.isPlaying ? LucideIcons.pause : LucideIcons.play,
                value.isPlaying ? '暂停' : '播放',
                toggle,
              ),
              Expanded(
                child: Text(
                  '${stamp(position)} / ${stamp(duration)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              button(
                value.volume == 0 ? LucideIcons.volumeX : LucideIcons.volume2,
                '调节音量',
                () {
                  volumeOpen = !volumeOpen;
                  show();
                },
              ),
              PopupMenuButton<double>(
                tooltip: '倍速',
                initialValue: value.playbackSpeed,
                onSelected: (v) {
                  player.setPlaybackSpeed(v);
                  show();
                },
                itemBuilder: (_) => [
                  for (final speed in [.5, .75, 1.0, 1.25, 1.5, 2.0])
                    PopupMenuItem(value: speed, child: Text('$speed×')),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    '${value.playbackSpeed}×',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
              button(
                widget.fullscreen ? LucideIcons.minimize : LucideIcons.maximize,
                widget.fullscreen ? '退出全屏' : '全屏',
                () => widget.onFullscreen(!widget.fullscreen),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: player,
    builder: (context, value, _) {
      if (failed || value.hasError) {
        return Stack(
          fit: StackFit.expand,
          children: [widget.fallback, header()],
        );
      }
      if (!value.isInitialized) {
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: toggleBars,
              child: MediaLoading(received: widget.received),
            ),
            if (visible) header(),
          ],
        );
      }
      final duration = value.duration.inMilliseconds.toDouble();
      final position = (drag ?? value.position.inMilliseconds.toDouble()).clamp(
        0.0,
        duration,
      );
      final showing = visible;
      return LayoutBuilder(
        builder: (context, box) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: toggleBars,
              onHorizontalDragUpdate: locked
                  ? null
                  : (details) {
                      setState(() {
                        drag =
                            ((drag ?? position) +
                                    details.delta.dx / box.maxWidth * duration)
                                .clamp(0.0, duration);
                        hud = '${stamp(drag!)} / ${stamp(duration)}';
                      });
                    },
              onHorizontalDragEnd: locked ? null : (_) => seek(drag),
              onHorizontalDragCancel: () {
                if (drag != null) seek(null);
              },
              onVerticalDragStart: locked
                  ? null
                  : (d) => verticalLeft = d.localPosition.dx < box.maxWidth / 2,
              onVerticalDragUpdate: locked
                  ? null
                  : (details) {
                      final diff = details.delta.dy / box.maxHeight * 1.6;
                      setState(() {
                        if (verticalLeft) {
                          brightness = (brightness - diff).clamp(.15, 1.0);
                          hud = '画面亮度 ${(brightness * 100).round()}%';
                        } else {
                          final volume = (player.value.volume - diff).clamp(
                            0.0,
                            1.0,
                          );
                          player.setVolume(volume);
                          hud = '音量 ${(volume * 100).round()}%';
                        }
                      });
                    },
              onVerticalDragEnd: (_) => seek(null),
              onVerticalDragCancel: () {
                if (hud != null && drag == null) seek(null);
              },
              child: Center(
                child: AspectRatio(
                  aspectRatio: value.aspectRatio,
                  child: VideoPlayer(player),
                ),
              ),
            ),
            if (brightness < 1)
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 1 - brightness),
                ),
              ),
            if (value.isBuffering)
              IgnorePointer(child: MediaLoading(received: widget.received)),
            if (hud != null)
              IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xb8000000),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      hud!,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (showing && !locked && !value.isPlaying && !value.isBuffering)
              Center(
                child: IconButton.filled(
                  tooltip: '继续播放',
                  onPressed: toggle,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 42),
                ),
              ),
            if (showing && !locked) controls(value, duration, position),
            if (showing && !widget.fullscreen) header(),
            if (showing && widget.fullscreen && !locked)
              Align(
                alignment: Alignment.topLeft,
                child: button(
                  LucideIcons.arrowLeft,
                  '返回视频',
                  () => widget.onFullscreen(false),
                ),
              ),
            if (showing && widget.fullscreen)
              Align(
                alignment: Alignment.centerLeft,
                child: button(
                  locked ? LucideIcons.lock : LucideIcons.lockOpen,
                  locked ? '解锁' : '锁定画面',
                  () {
                    locked = !locked;
                    volumeOpen = false;
                    show();
                  },
                ),
              ),
          ],
        ),
      );
    },
  );
}
