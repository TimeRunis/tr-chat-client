import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Introduce a newly received or sent message from below the composer.
///
/// The transform does not participate in layout, so the sliver keeps its
/// measured height while the bubble travels into place. Historical rows are
/// never wrapped by this widget.
class MessageEntrance extends StatefulWidget {
  const MessageEntrance({super.key, required this.child});
  final Widget child;

  @override
  State<MessageEntrance> createState() => _MessageEntranceState();
}

class _MessageEntranceState extends State<MessageEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Duration.zero,
      value: 0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = context.motion;
    if (!_started) {
      _started = true;
      _controller.duration = duration;
      if (duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller.forward();
      }
    } else if (duration == Duration.zero && !_controller.isCompleted) {
      _controller.value = 1;
    } else if (_controller.duration != duration) {
      _controller.duration = duration;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) {
      final progress = Curves.easeOutCubic.transform(_controller.value);
      final opacity = Curves.easeOut.transform(
        (_controller.value / .22).clamp(0.0, 1.0),
      );
      return Opacity(
        opacity: opacity,
        child: Transform.translate(
          offset: Offset(0, 72 * (1 - progress)),
          child: child,
        ),
      );
    },
  );
}

/// Keep both endpoints stationary while the selected Hero moves between them.
Widget fadePage(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) => TrMotionBuilder(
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
