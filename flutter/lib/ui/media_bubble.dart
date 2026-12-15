import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class MediaBubble extends StatelessWidget {
  const MediaBubble({
    super.key,
    required this.child,
    required this.video,
    this.overlay,
  });
  final Widget child;
  final bool video;
  final Widget? overlay;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 328, maxWidth: 296),
      child: Stack(
        alignment: Alignment.center,
        children: [
          child,
          if (overlay case final control?)
            Positioned.fill(child: control)
          else if (video)
            const Positioned.fill(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// The image sets the bubble size. The overlay never changes its aspect ratio.
class MediaUploadBubble extends StatelessWidget {
  const MediaUploadBubble({
    super.key,
    required this.child,
    required this.progress,
    required this.onCancel,
    required this.failed,
  });

  final Widget child;
  final double progress;
  final VoidCallback? onCancel;
  final bool failed;

  static const maskColor = Color(0x66484848);

  @override
  Widget build(BuildContext context) => MediaBubble(
    video: false,
    overlay: ColoredBox(
      color: maskColor,
      child: failed
          ? null
          : Center(
              child: SizedBox.square(
                dimension: 52,
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: Stack(
                    alignment: Alignment.center,
                    fit: StackFit.expand,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(2),
                        child: CircularProgressIndicator(
                          value: onCancel == null
                              ? null
                              : progress.clamp(0.0, 1.0),
                          semanticsLabel: onCancel == null ? '发送中' : '上传进度',
                          strokeCap: StrokeCap.round,
                          strokeWidth: 3,
                          color: Colors.white,
                          backgroundColor: Colors.white38,
                        ),
                      ),
                      if (onCancel != null)
                        IconButton(
                          tooltip: '取消上传',
                          onPressed: onCancel,
                          icon: const Icon(
                            LucideIcons.x,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    ),
    child: child,
  );
}
