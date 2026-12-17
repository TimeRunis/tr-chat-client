import 'package:flutter/gestures.dart'
    show DragStartBehavior, PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import 'chat_colors.dart';
import 'motion.dart';
import 'theme.dart';

/// Keep the message mounted throughout selection so image streams, video
/// thumbnails and text layout survive entering and leaving the mode.
class SelectableMessageRow extends StatelessWidget {
  const SelectableMessageRow({
    super.key,
    required this.selecting,
    required this.checked,
    required this.toggle,
    required this.child,
  });

  final bool selecting, checked;
  final VoidCallback? toggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tint = readableAccent(
      context.accent,
      context.chatColor(ChatColor.background),
    );
    final end = selecting ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: end, end: end),
      curve: Curves.easeOutCubic,
      duration: context.feedbackTime,
      child: IgnorePointer(ignoring: selecting, child: child),
      builder: (_, value, message) => Material(
        color: checked
            ? tint.withValues(alpha: .13 * value)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: selecting ? toggle : null,
          hoverColor: tint.withValues(alpha: .055),
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(left: 48 * value),
                child: message,
              ),
              if (value > 0)
                Positioned(
                  left: 48 * (value - 1),
                  width: 48,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Checkbox(
                      shape: const CircleBorder(),
                      value: checked,
                      onChanged: toggle == null ? null : (_) => toggle!(),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A desktop drag is distinct from a click, a trackpad scroll and a touch pan.
class SelectionMarquee extends StatefulWidget {
  const SelectionMarquee({
    super.key,
    required this.enabled,
    required this.onStart,
    required this.onSelect,
    required this.child,
  });
  final bool enabled;
  final VoidCallback onStart;
  final ValueChanged<Rect> onSelect;
  final Widget child;

  @override
  State<SelectionMarquee> createState() => _SelectionMarqueeState();
}

class _SelectionMarqueeState extends State<SelectionMarquee> {
  Offset? origin;
  Rect? bounds;

  @override
  void didUpdateWidget(SelectionMarquee oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      origin = null;
      bounds = null;
    }
  }

  void _update(DragUpdateDetails details) {
    if (origin == null || !widget.enabled) return;
    final box = context.findRenderObject()! as RenderBox;
    final area = Rect.fromPoints(
      origin!,
      details.localPosition,
    ).inflate(.5).intersect(Offset.zero & box.size);
    setState(() => bounds = area);
    widget.onSelect(area.shift(box.localToGlobal(Offset.zero)));
  }

  void _finish() {
    if (origin == null) return;
    setState(() {
      bounds = null;
      origin = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tint = readableAccent(
      context.highlight,
      context.chatColor(ChatColor.background),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      supportedDevices: const {PointerDeviceKind.mouse},
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: !widget.enabled
          ? null
          : (d) {
              origin = d.localPosition;
              widget.onStart();
            },
      onPanUpdate: widget.enabled ? _update : null,
      onPanEnd: widget.enabled ? (_) => _finish() : null,
      onPanCancel: widget.enabled ? _finish : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (bounds case final rect?)
            Positioned.fromRect(
              rect: rect,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('message-marquee'),
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .10),
                    border: Border.all(color: tint),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
