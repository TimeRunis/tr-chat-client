import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Reserves one shared space below the composer for the keyboard and trays.
class KeyboardPanel extends StatefulWidget {
  const KeyboardPanel({
    super.key,
    required this.keyboardInset,
    required this.inputFocused,
    required this.showEmoji,
    required this.emoji,
    this.attachments,
  });

  final double keyboardInset;
  final bool inputFocused, showEmoji;
  final Widget emoji;
  final Widget? attachments;

  @override
  State<KeyboardPanel> createState() => _KeyboardPanelState();
}

class _KeyboardPanelState extends State<KeyboardPanel> {
  Timer? _settle;
  bool _switching = false;
  double _keyboardHeight = 0;

  @override
  void didUpdateWidget(KeyboardPanel old) {
    super.didUpdateWidget(old);
    final inset = widget.keyboardInset;
    if (widget.showEmoji ||
        !widget.inputFocused ||
        widget.attachments != null) {
      if (widget.showEmoji &&
          !old.showEmoji &&
          !_switching &&
          old.keyboardInset >= 112) {
        _keyboardHeight = old.keyboardInset;
      }
      _settle?.cancel();
      _switching = false;
      return;
    }
    if (old.showEmoji) {
      _switching = switch (Theme.of(context).platform) {
        TargetPlatform.android || TargetPlatform.iOS => true,
        _ => false,
      };
    } else if (inset == old.keyboardInset) {
      return;
    }

    // Ignore intermediate IME frames. A smaller keyboard must not collapse
    // the tray to the first inset and then push the composer back up again.
    _settle?.cancel();
    if (!_switching && inset == 0) return;
    _settle = Timer(
      // A floating or hardware keyboard may never report a bottom inset.
      Duration(milliseconds: inset == 0 ? 450 : 64),
      () {
        if (inset >= 112) _keyboardHeight = inset;
        if (_switching) setState(() => _switching = false);
      },
    );
  }

  double get _height {
    final screen = MediaQuery.sizeOf(context).height;
    final fallback = (screen * .40).clamp(98.0, 312.0) + 14;
    return _keyboardHeight >= 112
        ? _keyboardHeight.clamp(
            112.0,
            (screen - 190).clamp(112.0, double.infinity),
          )
        : fallback;
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.showEmoji || _switching
        ? SizedBox(
            height: _height,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: IgnorePointer(
                ignoring: !widget.showEmoji,
                child: widget.emoji,
              ),
            ),
          )
        : Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: widget.keyboardInset),
            padding: widget.attachments == null
                ? null
                : const EdgeInsets.only(bottom: 14),
            child: widget.attachments,
          );
    if (context.feedbackTime == Duration.zero) return content;
    return AnimatedSize(
      duration: context.feedbackTime,
      alignment: Alignment.topCenter,
      curve: Curves.easeOutCubic,
      child: content,
    );
  }
}
