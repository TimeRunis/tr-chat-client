import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../domain/file_size.dart';

export '../domain/file_size.dart';

class FileCard extends StatelessWidget {
  const FileCard(
    this.name,
    this.size, {
    super.key,
    this.icon = LucideIcons.file,
    this.action,
    this.onTap,
    this.progress,
    this.cancel,
  });
  final String name;
  final int size;
  final IconData icon;
  final String? action;
  final VoidCallback? onTap, cancel;
  final double? progress;
  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    return SizedBox(
      width: 300,
      child: Material(
        color: ui.canvas,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: ui.line),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            child: Row(
              children: [
                TrIcon(icon, size: 24, color: ui.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TrText(
                        name,
                        style: TextStyle(
                          color: ui.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                      const SizedBox(height: 4),
                      TrText(
                        [readableSize(size), ?action].join(' · '),
                        style: ui.caption,
                      ),
                      if (progress != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: LinearProgressIndicator(value: progress),
                        ),
                    ],
                  ),
                ),
                if (cancel != null)
                  IconButton(
                    tooltip: '取消上传',
                    onPressed: cancel,
                    icon: const Icon(LucideIcons.x, size: 18),
                  )
                else if (onTap != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: TrIcon(
                      LucideIcons.arrowDownToLine,
                      size: 16,
                      color: ui.muted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
