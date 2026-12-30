import 'dart:async';

import 'package:flutter/gestures.dart' show kPrimaryButton, kTouchSlop;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Observe holds without competing with text selection or the list's scroll.
class BubblePress extends StatefulWidget {
  const BubblePress({super.key, required this.child});
  final Widget child;

  @override
  State<BubblePress> createState() => _BubblePressState();
}

class _BubblePressState extends State<BubblePress> {
  Timer? _delay;
  PointerDownEvent? _down;
  bool _held = false;

  void _start(PointerDownEvent event) {
    if (_down != null ||
        event.buttons != kPrimaryButton ||
        context.motion == Duration.zero) {
      return;
    }
    _down = event;
    _delay = Timer(const Duration(milliseconds: 160), () {
      setState(() => _held = true);
    });
  }

  void _end(PointerEvent event) {
    if (event.pointer != _down?.pointer) return;
    _delay?.cancel();
    _down = null;
    if (_held) setState(() => _held = false);
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = context.feedbackTime;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _start,
      onPointerMove: (event) {
        final down = _down;
        if (down != null &&
            (event.position - down.position).distance > kTouchSlop) {
          _end(event);
        }
      },
      onPointerCancel: _end,
      onPointerUp: _end,
      child: AnimatedScale(
        scale: _held && duration != Duration.zero ? .95 : 1,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
