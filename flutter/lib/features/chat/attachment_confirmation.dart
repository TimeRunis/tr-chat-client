import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../data/local_files.dart';

import '../../ui/feedback.dart';

class OriginalUploadRow extends StatelessWidget {
  const OriginalUploadRow(this.original, this.onChanged, {super.key});

  final bool original;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: MergeSemantics(
      child: TrMenuRow(
        '原图上传',
        subtitle: Text(
          original ? '保留原始格式和画质' : '默认将图片压缩为 WebP',
          style: context.ui.caption,
        ),
        trailing: Switch(value: original, onChanged: onChanged),
        onTap: () => onChanged(!original),
      ),
    ),
  );
}

class AttachmentConfirmation extends StatefulWidget {
  const AttachmentConfirmation(
    this.recipient,
    this.paths, {
    super.key,
    this.initialOriginal = false,
  });
  final String recipient;
  final List<String> paths;
  final bool initialOriginal;

  @override
  State<AttachmentConfirmation> createState() => _AttachmentConfirmationState();
}

class _AttachmentConfirmationState extends State<AttachmentConfirmation> {
  late bool original = widget.initialOriginal;
  late final photos = widget.paths.every(LocalFiles.isImage);

  Widget thumbnail(String path, {bool large = false}) {
    final icon = Icon(
      LocalFiles.isImage(path)
          ? LucideIcons.image
          : LocalFiles.isVideo(path)
          ? LucideIcons.video
          : LucideIcons.file,
      color: context.ui.muted,
    );
    return Tooltip(
      message: p.basename(path),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: context.ui.soft,
          child: LocalFiles.isImage(path)
              ? Image.file(
                  File(path),
                  cacheWidth: large ? 800 : 280,
                  fit: large ? BoxFit.contain : BoxFit.cover,
                  errorBuilder: (_, _, _) => icon,
                )
              : icon,
        ),
      ),
    );
  }

  Widget attachments() {
    final paths = widget.paths;
    if (photos && paths.length == 1) {
      return SizedBox(height: 230, child: thumbnail(paths.single, large: true));
    }
    if (photos) {
      final columns = paths.length == 2 ? 2 : 3;
      return LayoutBuilder(
        builder: (context, constraints) {
          final rows = (paths.length / columns).ceil().clamp(1, 2);
          final side =
              (constraints.maxWidth - 15 - (columns - 1) * 6) / columns;
          return SizedBox(
            height: rows * side + (rows - 1) * 6,
            child: TrFastScrollView(
              slivers: [
                SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: paths.length,
                  itemBuilder: (_, i) => thumbnail(paths[i]),
                ),
              ],
            ),
          );
        },
      );
    }
    return SizedBox(
      height: paths.length.clamp(1, 4) * 64.0,
      child: TrFastScrollView(
        slivers: [
          SliverFixedExtentList.builder(
            itemExtent: 64,
            itemCount: paths.length,
            itemBuilder: (_, i) => Row(
              children: [
                SizedBox.square(dimension: 52, child: thumbnail(paths[i])),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    p.basename(paths[i]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => TrPanelDialog(
    '发送附件',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('发送给 ${widget.recipient}', style: context.ui.caption),
        const SizedBox(height: 12),
        attachments(),
        if (widget.paths.any(LocalFiles.isImage))
          OriginalUploadRow(original, (v) => setState(() => original = v)),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, original),
                child: Text('确认发送（${widget.paths.length}）'),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

Future<bool> sendPaths(
  BuildContext context,
  ChatController controller,
  Timeline recipient,
  List<String> paths,
  bool original, {
  required bool Function() current,
  bool fromComposer = false,
}) async {
  if (!current()) return false;
  final prepared = <PendingFile>[];
  final errors = <String>[];
  try {
    for (final path in paths) {
      if (!current()) return false;
      try {
        prepared.add(await LocalFiles.prepareDrop(path, original: original));
      } catch (e) {
        errors.add(e is ChatError ? e.message : '无法读取文件，请检查权限和磁盘空间');
      }
    }
    if (!context.mounted || !current()) return false;
    if (errors.isNotEmpty) {
      final hint = errors.length == 1
          ? errors.first
          : '${errors.length} 项未发送，${errors.first}';
      showFeedback(context, hint);
    }
    if (prepared.isEmpty) return false;
    if (fromComposer && recipient.replying?.recalled == true) {
      showFeedback(context, '原消息已撤回，请先取消回复');
      return false;
    }
    controller.sendFiles(
      recipient,
      List.of(prepared),
      fromComposer: fromComposer,
    );
    prepared.clear();
    return true;
  } finally {
    for (final file in prepared) {
      await LocalFiles.release(file.path);
    }
  }
}
