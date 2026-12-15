import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Keep both endpoints stationary while the selected Hero moves between them.
Widget fadePage(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) => MotionBuilder(
  animation: animation,
  builder: (t, child) => Opacity(opacity: t, child: child),
  child: child,
);

/// A flight should reuse the decoded preview, without mounting another loader.
class FlyingThumbnail extends StatelessWidget {
  const FlyingThumbnail({
    super.key,
    required this.tag,
    required this.child,
    required this.preview,
    required this.radius,
    this.expand = false,
  });
  final Object tag;
  final Widget child, preview;
  final double radius;
  final bool expand;

  @override
  Widget build(BuildContext context) => Hero(
    tag: tag,
    curve: Curves.easeOutCubic,
    createRectTween: (begin, end) => RectTween(begin: begin, end: end),
    flightShuttleBuilder: (_, animation, _, _, _) => AnimatedBuilder(
      animation: animation,
      builder: (_, child) {
        final t = animation.value;
        return ClipRRect(
          borderRadius: BorderRadius.circular(
            radius + ((expand ? 0 : 8) - radius) * t,
          ),
          child: expand
              ? Opacity(
                  opacity:
                      1 -
                      const Interval(
                        .62,
                        1,
                        curve: Curves.easeInOut,
                      ).transform(t),
                  child: child,
                )
              : child,
        );
      },
      child: preview,
    ),
    child: child,
  );
}
