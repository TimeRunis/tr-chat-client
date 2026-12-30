import 'package:flutter/gestures.dart'
    show DragStartBehavior, PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Paint the squeeze without changing the height of the scrolling message.
class SwipeReply extends StatefulWidget {
  const SwipeReply({super.key, required this.child, required this.onReply});
  final Widget child;
  final VoidCallback? onReply;

  @override
  State<SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<SwipeReply> {
  double distance = 0;
  double _compression = 0;

  void finish({bool cancel = false}) {
    if (distance == 0) return;
    final choose = !cancel && distance.abs() >= 1;
    setState(() => distance = 0);
    if (choose) widget.onReply?.call();
  }

  @override
  void didUpdateWidget(SwipeReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onReply == null) distance = 0;
  }

  @override
  Widget build(BuildContext context) {
    final adaptive = context.trAdaptive;
    final threshold = adaptive.componentSize(56);
    final active = widget.onReply != null;
    // Touch competes before SelectableText. Mouse drags compete after the
    // content so the user can still drag to select a range of text.
    Widget detector({Widget? child}) => GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: child == null
          ? const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            }
          : const {PointerDeviceKind.mouse},
      onHorizontalDragStart: active
          ? (_) {
              // Bound the squeeze in pixels so the far edge still moves with the
              // drag, even on a wide desktop window.
              final width = context.size!.width;
              _compression = (threshold * .38 / width).clamp(0.0, .12);
            }
          : null,
      onHorizontalDragUpdate: active
          ? (details) {
              setState(
                () => distance = (distance + details.delta.dx / threshold)
                    .clamp(-1.6, 1.6),
              );
            }
          : null,
      onHorizontalDragEnd: active ? (_) => finish() : null,
      onHorizontalDragCancel: active ? () => finish(cancel: true) : null,
      child: child,
    );
    return detector(
      child: LayoutBuilder(
        builder: (context, constraints) => TweenAnimationBuilder<double>(
          duration: distance == 0 ? context.feedbackTime : Duration.zero,
          curve: Curves.easeOutCubic,
          tween: Tween(begin: 0, end: distance),
          child: widget.child,
          builder: (context, value, child) {
            final amount = value.abs().clamp(0.0, 1.0);
            final squeeze = context.motion == Duration.zero ? 0.0 : amount;
            final offset =
                value.sign *
                threshold *
                (amount * .78 + (value.abs() - amount) * .15);
            // The list clips content outside its viewport. Keep both ends of
            // a full-width row within the reserved chat gutter. Scaling pulls
            // the far edge inward, so include the exact compression amount in
            // the translation allowance.
            final compressionInset =
                constraints.maxWidth * _compression * squeeze;
            final gutter = adaptive.space(16);
            final safeOffset =
                offset.sign *
                offset.abs().clamp(0.0, gutter + compressionInset);
            final left = value > 0;
            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Transform.translate(
                  key: const ValueKey('swipe-reply-translation'),
                  offset: Offset(safeOffset, 0),
                  child: Transform.scale(
                    alignment: left
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    scaleX: 1 - _compression * squeeze,
                    scaleY: 1 - .04 * squeeze,
                    child: child,
                  ),
                ),
                if (amount > 0)
                  Positioned(
                    left: left ? 0 : null,
                    right: left ? null : 0,
                    child: Transform.scale(
                      scale: amount,
                      child: CircleAvatar(
                        radius: adaptive.componentSize(16),
                        backgroundColor: amount >= 1
                            ? context.accent
                            : context.ui.soft,
                        child: Icon(
                          LucideIcons.reply,
                          size: 17,
                          color: amount >= 1
                              ? readableOn(context.accent)
                              : context.ui.muted,
                        ),
                      ),
                    ),
                  ),
                if (active)
                  Positioned.fill(
                    key: const ValueKey('gesture'),
                    child: detector(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class ReplyStrip extends StatelessWidget {
  const ReplyStrip({
    super.key,
    required this.sender,
    required this.preview,
    this.locate,
    this.cancel,
  });
  final String sender, preview;
  final VoidCallback? locate, cancel;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final adaptive = context.trAdaptive;
    final color = Color.alphaBlend(
      context.accent.withValues(alpha: .08),
      ui.panel,
    );
    final accent = readableAccent(context.accent, color);
    final composing = cancel != null;
    return Padding(
      padding: EdgeInsets.only(bottom: adaptive.space(5),right: adaptive.space(15),left: adaptive.space(15)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: composing ? double.infinity : adaptive.componentSize(320),
        ),
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(adaptive.componentSize(12)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: locate,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: adaptive.space(10),
                vertical: adaptive.space(6),
              ),
              child: Row(
                mainAxisSize: composing ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Container(
                    width: 3,
                    height: adaptive.componentSize(32),
                    color: accent,
                  ),
                  SizedBox(width: adaptive.space(9)),
                  Flexible(
                    fit: composing ? FlexFit.tight : FlexFit.loose,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '回复 $sender',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ui.caption.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ui.caption.copyWith(
                            color: readableOn(color).withValues(alpha: .75),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (composing)
                    TrToolButton(LucideIcons.x, '取消回复', cancel, size: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
