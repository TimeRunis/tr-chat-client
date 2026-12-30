import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

const _move = Interval(0, .66, curve: Curves.easeOutCubic);

class ConversationPage extends Page<void> {
  const ConversationPage({
    super.key,
    required this.child,
    required this.origin,
  });
  final Widget child;
  final Rect? origin;

  @override
  Route<void> createRoute(BuildContext context) {
    final duration = origin == null ? Duration.zero : context.motion;
    var opened = false;
    return PageRouteBuilder<void>(
      settings: this,
      transitionDuration: duration,
      reverseTransitionDuration: duration * .6,
      pageBuilder: (context, _, _) =>
          (ModalRoute.settingsOf(context)! as ConversationPage).child,
      transitionsBuilder: (context, animation, _, child) {
        if (animation.isCompleted) opened = true;
        return ConversationReveal(
          origin: (ModalRoute.settingsOf(context)! as ConversationPage).origin,
          progress: animation.value,
          closing: opened && animation.status == AnimationStatus.reverse,
          child: child,
        );
      },
    );
  }
}

/// Keep the list at full width while sliding it beyond the left edge.
/// Only the occupied width changes, so search and scroll state stay intact.
class SlidingSidebar extends StatelessWidget {
  const SlidingSidebar({
    super.key,
    required this.open,
    required this.width,
    required this.child,
  });
  final bool open;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: open ? 1.0 : 0.0),
    duration: context.motion,
    curve: Curves.easeOutCubic,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: width, child: child),
        const VerticalDivider(width: 1),
      ],
    ),
    builder: (context, t, content) => Visibility(
      visible: t > 0,
      maintainState: true,
      child: ExcludeFocus(
        excluding: !open,
        child: IgnorePointer(
          ignoring: !open,
          child: ClipRect(
            child: Align(
              alignment: Alignment.centerRight,
              widthFactor: t,
              child: content,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The desktop detail pane shares its route with the conversation list.
class SplitConversation extends StatelessWidget {
  const SplitConversation({
    super.key,
    required this.origin,
    required this.onEnd,
    required this.child,
  });
  final Rect? origin;
  final VoidCallback onEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: origin == null ? 1 : 0, end: 1),
    duration: context.motion,
    onEnd: onEnd,
    child: child,
    builder: (_, t, child) =>
        ConversationReveal(origin: origin, progress: t, child: child!),
  );
}

/// Keep one live page at its final layout size. Only the rounded viewport
/// moves and grows, so text, images and the composer never reflow mid-flight.
class ConversationReveal extends StatelessWidget {
  const ConversationReveal({
    super.key,
    required this.origin,
    required this.progress,
    this.closing = false,
    required this.child,
  });
  final Rect? origin;
  final double progress;
  final bool closing;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final start = origin ?? Offset.zero & size;
      final t = origin == null ? 1.0 : progress;
      final move = closing
          ? Curves.easeInCubic.transform(t)
          : _move.transform(t);
      final grow = closing ? move : Curves.decelerate.transform(t);
      final topLeft = start.topLeft * (1 - move);
      final width = start.width + (size.width - start.width) * move;
      final height = start.height + (size.height - start.height) * grow;
      final radius = BorderRadius.circular(12 * (1 - grow));
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: topLeft.dx,
            top: topLeft.dy,
            width: width,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: t == 1
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: .14 * (1 - grow),
                          ),
                          blurRadius: 18,
                          offset: const Offset(0, 4),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                clipBehavior: t == 1 ? Clip.none : Clip.antiAlias,
                child: AbsorbPointer(
                  absorbing: t < 1,
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: size.width,
                    maxWidth: size.width,
                    minHeight: size.height,
                    maxHeight: size.height,
                    child: Material(
                      color: context.ui.canvas,
                      child: _Opening(
                        hiddenHeight: (size.height - height).clamp(
                          0.0,
                          size.height,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _Opening extends InheritedWidget {
  const _Opening({required this.hiddenHeight, required super.child});
  final double hiddenHeight;
  @override
  bool updateShouldNotify(_Opening oldWidget) =>
      hiddenHeight != oldWidget.hiddenHeight;
}

/// Chat history is bottom-aligned. Bring the newest bubbles into the opening
/// while the title stays pinned. The input field follows at the bottom.
class ConversationBody extends StatelessWidget {
  const ConversationBody({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final hidden =
        context.dependOnInheritedWidgetOfExactType<_Opening>()?.hiddenHeight ??
        0;
    return ClipRect(
      child: Transform.translate(offset: Offset(0, -hidden), child: child),
    );
  }
}
