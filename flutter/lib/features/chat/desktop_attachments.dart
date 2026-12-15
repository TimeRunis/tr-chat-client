import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/local_files.dart';
import '../../ui/controls.dart';
import '../../ui/fast_scroll_view.dart';
import '../../ui/theme.dart';

class DesktopAttachments extends StatefulWidget {
  const DesktopAttachments(this.recipient, this.paths, {super.key});
  final String recipient;
  final List<String> paths;

  @override
  State<DesktopAttachments> createState() => _DesktopAttachmentsState();
}

class _DesktopAttachmentsState extends State<DesktopAttachments> {
  bool original = false;

  @override
  Widget build(BuildContext context) => PanelDialog(
    '发送附件',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('发送给 ${widget.recipient}', style: context.ui.caption),
        const SizedBox(height: 12),
        SizedBox(
          height: widget.paths.length.clamp(1, 5) * 48.0,
          child: FastScrollView(
            slivers: [
              SliverFixedExtentList.builder(
                itemExtent: 48,
                itemCount: widget.paths.length,
                itemBuilder: (context, index) {
                  final path = widget.paths[index];
                  final icon = LocalFiles.isImage(path)
                      ? LucideIcons.image
                      : LocalFiles.isVideo(path)
                      ? LucideIcons.video
                      : LucideIcons.file;
                  return Row(
                    children: [
                      Icon(icon, size: 20, color: context.ui.muted),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Tooltip(
                          message: path,
                          child: Text(
                            p.basename(path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        if (widget.paths.any(LocalFiles.isImage))
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('原图上传'),
            subtitle: const Text('默认将图片压缩为 WebP'),
            value: original,
            onChanged: (v) => setState(() => original = v!),
          ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => Navigator.pop(context, original),
          child: Text('确认发送（${widget.paths.length}）'),
        ),
      ],
    ),
  );
}
