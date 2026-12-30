import 'dart:async';

import 'package:flutter/gestures.dart'
    show DragStartBehavior, PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'chat_colors.dart';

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
    final end = selecting ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: end, end: end),
      curve: Curves.easeOutCubic,
      duration: context.feedbackTime,
      child: IgnorePointer(ignoring: selecting, child: child),
      builder: (_, value, message) => Material(
        color: Colors.transparent,
        clipBehavior: Clip.none,
        child: InkWell(
          onTap: selecting ? toggle : null,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          child: Stack(
            clipBehavior: Clip.none,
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
    this.controller,
    this.reverse = false,
  });
  final bool enabled;
  final VoidCallback onStart;
  final ValueChanged<Rect> onSelect;
  final Widget child;
  final ScrollController? controller;
  final bool reverse;

  @override
  State<SelectionMarquee> createState() => _SelectionMarqueeState();
}

class _SelectionMarqueeState extends State<SelectionMarquee> {
  Offset? origin;
  Offset? pointer;
  Rect? bounds;
  Timer? edgeScroll;
  static const _edge = 48.0;

  @override
  void didUpdateWidget(SelectionMarquee oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      origin = null;
      pointer = null;
      bounds = null;
      edgeScroll?.cancel();
      edgeScroll = null;
    }
  }

  void _update(DragUpdateDetails details) {
    if (origin == null || !widget.enabled) return;
    pointer = details.localPosition;
    _recomputeSelection();
    _updateEdgeScroll();
  }

  void _recomputeSelection({bool checkpoint = false}) {
    if (origin == null || pointer == null || !widget.enabled) return;
    final box = context.findRenderObject()! as RenderBox;
    final area = Rect.fromPoints(
      origin!,
      pointer!,
    ).inflate(.5).intersect(Offset.zero & box.size);
    setState(() => bounds = area);
    if (checkpoint) widget.onStart();
    widget.onSelect(area.shift(box.localToGlobal(Offset.zero)));
  }

  bool _scrollNotification(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification ||
        notification.dragDetails != null ||
        origin == null ||
        !widget.enabled) {
      return false;
    }
    widget.onStart();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recomputeSelection();
    });
    return false;
  }

  void _updateEdgeScroll() {
    final y = pointer?.dy;
    final height = context.size?.height;
    final controller = widget.controller;
    final nearEdge =
        y != null &&
        height != null &&
        controller != null &&
        controller.hasClients &&
        (y < _edge || y > height - _edge);
    if (!nearEdge) {
      edgeScroll?.cancel();
      edgeScroll = null;
      return;
    }
    if (edgeScroll != null) return;
    edgeScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted ||
          origin == null ||
          pointer == null ||
          !controller.hasClients) {
        edgeScroll?.cancel();
        edgeScroll = null;
        return;
      }
      final currentPointer = pointer!;
      final viewportHeight = context.size!.height;
      final distance = currentPointer.dy < _edge
          ? currentPointer.dy
          : viewportHeight - currentPointer.dy;
      final intensity = (1 - (distance / _edge).clamp(0.0, 1.0));
      final top = currentPointer.dy < _edge;
      final direction = top
          ? (widget.reverse ? 1.0 : -1.0)
          : (widget.reverse ? -1.0 : 1.0);
      final position = controller.position;
      final next = (position.pixels + direction * 14 * intensity).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((next - position.pixels).abs() < .1) return;
      widget.onStart();
      controller.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _recomputeSelection();
      });
    });
  }

  void _finish() {
    if (origin == null) return;
    edgeScroll?.cancel();
    edgeScroll = null;
    setState(() {
      bounds = null;
      origin = null;
      pointer = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tint = readableAccent(
      context.highlight,
      context.chatColor(ChatColor.background),
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _scrollNotification,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: const {PointerDeviceKind.mouse},
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: !widget.enabled
            ? null
            : (d) {
                origin = d.localPosition;
                pointer = d.localPosition;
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
      ),
    );
  }

  @override
  void dispose() {
    edgeScroll?.cancel();
    super.dispose();
  }
}
