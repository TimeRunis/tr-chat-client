import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Takes up a row above the workspace so the composer and tabs stay usable.
class MessageBanner extends StatefulWidget {
  const MessageBanner({
    super.key,
    required this.title,
    required this.body,
    this.onOpen,
    required this.onClose,
  });
  final String title, body;
  final VoidCallback? onOpen;
  final VoidCallback onClose;

  @override
  State<MessageBanner> createState() => _MessageBannerState();
}

class _MessageBannerState extends State<MessageBanner> {
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer(const Duration(seconds: 4), () => widget.onClose());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.ui.selected,
    child: Row(
      children: [
        SizedBox(width: context.trAdaptive.space(14)),
        const TrIcon(LucideIcons.messageCircle, size: 18),
        SizedBox(width: context.trAdaptive.space(10)),
        Expanded(
          child: TrText(
            widget.title.isEmpty
                ? widget.body
                : '${widget.title}  ${widget.body}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            autoContrast: false,
          ),
        ),
        if (widget.onOpen != null)
          TextButton(onPressed: widget.onOpen, child: const Text('查看')),
        TrToolButton(LucideIcons.x, '关闭提醒', widget.onClose, size: 17),
      ],
    ),
  );
}
