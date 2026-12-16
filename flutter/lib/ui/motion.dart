import 'package:material_ui/material_ui.dart';

import '../application/performance.dart';

/// One duration for screen transitions. Short feedback follows the same
/// setting without slowing down gestures, playback or network timers.
extension Motion on BuildContext {
  Duration get motion {
    if (MediaQuery.disableAnimationsOf(this)) return Duration.zero;
    return dependOnInheritedWidgetOfExactType<MotionScope>()?.duration ??
        const Duration(milliseconds: PerformanceSettings.defaultMs);
  }

  Duration get feedbackTime => motion * .36;

  AnimationStyle get dialogMotion => AnimationStyle(
    duration: motion,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
}

class MotionScope extends InheritedWidget {
  const MotionScope({super.key, required this.duration, required super.child});
  final Duration duration;
  @override
  bool updateShouldNotify(MotionScope oldWidget) =>
      duration != oldWidget.duration;
}

/// Keep the same curve if an opening route is dismissed mid-flight.
class MotionBuilder extends StatefulWidget {
  const MotionBuilder({
    super.key,
    required this.animation,
    required this.builder,
    required this.child,
  });
  final Animation<double> animation;
  final Widget Function(double progress, Widget child) builder;
  final Widget child;

  @override
  State<MotionBuilder> createState() => _MotionBuilderState();
}

class _MotionBuilderState extends State<MotionBuilder> {
  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late CurvedAnimation curve = _curve();

  @override
  void didUpdateWidget(MotionBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      curve.dispose();
      curve = _curve();
    }
  }

  @override
  void dispose() {
    curve.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: curve,
    child: widget.child,
    builder: (_, child) => widget.builder(curve.value, child!),
  );
}

class AppPageTransitions extends PageTransitionsBuilder {
  const AppPageTransitions(this.duration);
  final Duration duration;
  @override
  Duration get transitionDuration => duration;
  @override
  Duration get reverseTransitionDuration => duration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (duration == Duration.zero || route.isFirst) return child;
    return MotionBuilder(
      animation: animation,
      child: child,
      builder: (t, child) => FractionalTranslation(
        translation: Offset(.08 * (1 - t), 0),
        child: Opacity(opacity: t, child: child),
      ),
    );
  }
}
