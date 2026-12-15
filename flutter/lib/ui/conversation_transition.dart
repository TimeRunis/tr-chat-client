import 'package:material_ui/material_ui.dart';

import 'theme.dart';

const _duration = Duration(milliseconds: 500);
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
    final animate = origin != null && !MediaQuery.disableAnimationsOf(context);
    return PageRouteBuilder<void>(
      settings: this,
      transitionDuration: animate ? _duration : Duration.zero,
      reverseTransitionDuration: animate
          ? const Duration(milliseconds: 300)
          : Duration.zero,
      pageBuilder: (context, _, _) =>
          (ModalRoute.settingsOf(context)! as ConversationPage).child,
      transitionsBuilder: (context, animation, _, child) => ConversationReveal(
        origin: (ModalRoute.settingsOf(context)! as ConversationPage).origin,
        progress: animation.value,
        child: child,
      ),
    );
  }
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
    duration: _duration,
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
    required this.child,
  });
  final Rect? origin;
  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final start = origin ?? Offset.zero & size;
      final t = origin == null ? 1.0 : progress;
      final move = _move.transform(t);
      final grow = Curves.decelerate.transform(t);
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
