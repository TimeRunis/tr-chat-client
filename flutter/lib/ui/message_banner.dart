import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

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
        const SizedBox(width: 14),
        const Icon(LucideIcons.messageCircle, size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.title.isEmpty
                ? widget.body
                : '${widget.title}  ${widget.body}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (widget.onOpen != null)
          TextButton(onPressed: widget.onOpen, child: const Text('查看')),
        IconButton(
          tooltip: '关闭提醒',
          icon: const Icon(LucideIcons.x, size: 17),
          onPressed: widget.onClose,
        ),
      ],
    ),
  );
}
