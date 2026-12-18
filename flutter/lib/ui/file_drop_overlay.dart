import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class AvatarDropOverlay extends StatelessWidget {
  const AvatarDropOverlay({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.ui.canvas.withValues(alpha: .9),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: context.ui.muted, width: 1.5),
    ),
    child: Icon(LucideIcons.imageUp, size: 28, color: context.ui.ink),
  );
}

class FileDropOverlay extends StatelessWidget {
  const FileDropOverlay({
    super.key,
    required this.recipient,
    required this.original,
    required this.preparing,
  });

  final String recipient;
  final bool original, preparing;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ui.canvas.withValues(alpha: .94),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ui.muted, width: 1.5),
      ),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (preparing)
                const SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(LucideIcons.fileUp, size: 36, color: ui.ink),
              const SizedBox(height: 14),
              Text(
                preparing ? '正在准备文件…' : '松开预览发给「$recipient」的附件',
                style: ui.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (!preparing) ...[
                const SizedBox(height: 6),
                Text(
                  original ? '已预选原图上传' : '按住 Shift 松开可预选原图上传',
                  style: ui.caption,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
