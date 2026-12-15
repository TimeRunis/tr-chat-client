import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'theme.dart';

/// The element identifies the exact trigger, even when the same user appears
/// multiple times in a list. A sibling Hero in the panel avoids nesting heroes.
class PanelAnchor extends StatelessWidget {
  const PanelAnchor({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => Hero(
    tag: context,
    curve: Curves.easeOutCubic,
    createRectTween: _bounds,
    placeholderBuilder: (_, _, child) => child,
    child: builder(context),
  );
}

RectTween _bounds(Rect? begin, Rect? end) => RectTween(begin: begin, end: end);

Future<T?> showPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final duration = context.motion;
  if (context.widget is! PanelAnchor || duration == Duration.zero) {
    return showDialog<T>(
      context: context,
      builder: builder,
      animationStyle: context.dialogMotion,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  final box = context.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(
    box.size.center(Offset.zero),
    ancestor: navigator.context.findRenderObject(),
  );
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final route = PageRouteBuilder<T>(
    opaque: false,
    barrierColor: Colors.black54,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (page, animation, _) {
      final media = MediaQuery.of(page);
      final center = (media.padding + media.viewInsets)
          .deflateRect(Offset.zero & media.size)
          .center;
      return SafeArea(
        child: themes.wrap(
          _PanelFlight(
            tag: context,
            offset: origin - center,
            animation: animation,
            child: Builder(builder: builder),
          ),
        ),
      );
    },
  );
  navigator.push<T>(route);
  return route.completed;
}

class _PanelFlight extends InheritedWidget {
  const _PanelFlight({
    required this.tag,
    required this.offset,
    required this.animation,
    required super.child,
  });
  final Object tag;
  final Offset offset;
  final Animation<double> animation;
  @override
  bool updateShouldNotify(_PanelFlight oldWidget) =>
      tag != oldWidget.tag || offset != oldWidget.offset;
}

/// Only the rounded surface flies in the root overlay. The live form stays in
/// its own route, retaining focus, controllers and scroll position throughout.
class PanelSurface extends StatelessWidget {
  const PanelSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final flight = context.dependOnInheritedWidgetOfExactType<_PanelFlight>();
    final canvas = context.ui.canvas;
    final surface = Material(
      color: canvas,
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      child: child,
    );
    if (flight == null) return surface;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Hero(
            tag: flight.tag,
            curve: Curves.easeOutCubic,
            createRectTween: _bounds,
            flightShuttleBuilder: (_, animation, _, _, _) => AnimatedBuilder(
              animation: animation,
              builder: (_, _) {
                final t = animation.value;
                return Opacity(
                  opacity: 1 - const Interval(.30, .78).transform(t),
                  child: DecoratedBox(
                    key: const ValueKey('panel-flight'),
                    decoration: BoxDecoration(
                      color: canvas,
                      borderRadius: BorderRadius.circular(14 + 10 * t),
                      boxShadow: const [
                        BoxShadow(color: Colors.black12, blurRadius: 16),
                      ],
                    ),
                  ),
                );
              },
            ),
            child: const SizedBox.expand(),
          ),
        ),
        MotionBuilder(
          animation: flight.animation,
          child: surface,
          builder: (t, child) {
            return Transform.translate(
              offset: flight.offset * (1 - t),
              child: Transform.scale(
                scale: .12 + .88 * t,
                child: Opacity(
                  opacity: const Interval(.18, .6).transform(t),
                  child: child,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
