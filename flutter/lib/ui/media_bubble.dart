import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Size media against the message viewport, excluding sidebars and composer.
class MessageViewport extends InheritedWidget {
  const MessageViewport(this.size, {super.key, required super.child});
  final Size size;

  @override
  bool updateShouldNotify(MessageViewport oldWidget) => size != oldWidget.size;
}

/// Only enlarge thumbnails below the minimum long edge. Independent minimum
/// widths and heights would stretch panoramas or leave space around them.
class _MinimumEdge extends SingleChildRenderObjectWidget {
  const _MinimumEdge(this.edge, {required super.child});
  final double edge;

  @override
  _RenderMinimumEdge createRenderObject(BuildContext context) =>
      _RenderMinimumEdge(edge);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMinimumEdge renderObject,
  ) {
    renderObject.edge = edge;
  }
}

class _RenderMinimumEdge extends RenderProxyBox {
  _RenderMinimumEdge(this._edge);
  double _edge;

  set edge(double next) {
    if (next == _edge) return;
    _edge = next;
    markNeedsLayout();
  }

  Size _fit(Size natural, BoxConstraints bounds) {
    if (natural.isEmpty || natural.longestSide >= _edge) return natural;
    return bounds.constrainSizeAndAttemptToPreserveAspectRatio(
      natural * (_edge / natural.longestSide),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _fit(super.computeDryLayout(constraints), constraints);

  @override
  void performLayout() {
    super.performLayout();
    final fitted = _fit(size, constraints);
    if (fitted == size) return;
    child!.layout(BoxConstraints.tight(fitted), parentUsesSize: true);
    size = fitted;
  }
}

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
  Widget build(BuildContext context) {
    final area = context
        .dependOnInheritedWidgetOfExactType<MessageViewport>()
        ?.size;
    final maxWidth = area == null
        ? 296.0
        : (area.width * .5 + 36).clamp(144.0, 416.0);
    final maxHeight = area == null
        ? 328.0
        : math
              .min(area.width * .65 + 40, area.height * .56)
              .clamp(144.0, 464.0);
    final minimum = area == null
        ? 0.0
        : (area.width * .1 + 48).clamp(80.0, 116.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: maxWidth),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (area == null) child else _MinimumEdge(minimum, child: child),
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
