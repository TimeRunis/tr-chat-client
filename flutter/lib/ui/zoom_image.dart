import 'package:flutter/gestures.dart' show kDefaultMouseScrollToScaleFactor;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

class ZoomImage extends StatefulWidget {
  const ZoomImage({
    super.key,
    required this.child,
    required this.onZoom,
    this.pageWithWheel = false,
    this.onBackgroundTap,
  });
  final bool pageWithWheel;
  final VoidCallback? onBackgroundTap;
  final Widget child;
  final ValueChanged<bool> onZoom;
  @override
  State<ZoomImage> createState() => _ZoomImageState();
}

class _ZoomImageState extends State<ZoomImage>
    with SingleTickerProviderStateMixin {
  final matrix = TransformationController();
  late final animation = AnimationController(vsync: this)..addListener(animate);
  Matrix4Tween? tween;
  Offset focal = Offset.zero;
  int pointers = 0;
  bool zoomed = false;
  @override
  void initState() {
    super.initState();
    matrix.addListener(sync);
  }

  void sync() {
    final next = pointers > 1 || matrix.value.getMaxScaleOnAxis() > 1.01;
    if (next != zoomed) {
      zoomed = next;
      widget.onZoom(next);
    }
  }

  void animate() {
    matrix.value = tween!.transform(
      Curves.easeOutCubic.transform(animation.value),
    );
  }

  void doubleTap() {
    final target = Matrix4.identity();
    if (!zoomed) {
      target.translateByDouble(-1.5 * focal.dx, -1.5 * focal.dy, 0, 1);
      target.scaleByDouble(2.5, 2.5, 1, 1);
    }
    tween = Matrix4Tween(begin: matrix.value, end: target);
    animation.duration = context.feedbackTime;
    animation.forward(from: 0);
  }

  @override
  void dispose() {
    animation.dispose();
    matrix.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) {
      pointers++;
      sync();
    },
    onPointerUp: (_) {
      pointers--;
      sync();
    },
    onPointerCancel: (_) {
      pointers--;
      sync();
    },
    child: InteractiveViewer(
      transformationController: matrix,
      // Let the gallery handle wheel paging until the user zooms in.
      scaleFactor: widget.pageWithWheel && !zoomed
          ? double.infinity
          : kDefaultMouseScrollToScaleFactor,
      maxScale: 6,
      onInteractionStart: (_) => animation.stop(),
      panEnabled: zoomed,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (widget.onBackgroundTap != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onBackgroundTap,
            ),
          Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTapDown: (d) {
                final box = context.findRenderObject()! as RenderBox;
                focal = box.globalToLocal(d.globalPosition);
              },
              onDoubleTap: doubleTap,
              child: widget.child,
            ),
          ),
        ],
      ),
    ),
  );
}
