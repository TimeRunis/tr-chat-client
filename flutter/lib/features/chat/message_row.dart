import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../domain/models.dart';
import '../../data/local_files.dart';
import '../../ui/media_bubble.dart';
import '../../ui/bubble_press.dart';
import '../../ui/chat_colors.dart';
import '../../ui/file_card.dart';
import '../../ui/reply.dart';
import '../conversations/time_label.dart';
import 'mentions.dart';
import 'message_actions.dart';
import 'thumbnail.dart';

class RecallNotice extends StatelessWidget {
  const RecallNotice({
    super.key,
    required this.text,
    required this.time,
    required this.showDay,
  });
  final String text;
  final DateTime time;
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final ink = readableOn(context.chatColor(ChatColor.background));
    final style = context.ui.caption.copyWith(
      color: ink.withValues(alpha: .68),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(
        children: [
          if (showDay) ...[
            Text(dayLabel(time), style: style),
            const SizedBox(height: 14),
          ],
          Text(text, textAlign: TextAlign.center, style: style),
        ],
      ),
    );
  }
}

class MessageRow extends StatelessWidget {
  const MessageRow({
    super.key,
    required this.text,
    required this.name,
    required this.mine,
    required this.time,
    required this.mentions,
    this.avatar,
    this.thumbnail,
    this.showName = true,
    this.showDay = false,
    this.pending,
    this.retry,
    this.discard,
    this.file,
    this.open,
    this.cancel,
    this.actions,
    this.editedAt,
    this.quote,
  });
  final bool mine, showName, showDay;
  final DateTime time;
  final Mentions mentions;
  final DateTime? editedAt;
  final MessageActions? actions;
  final Widget? avatar;
  final Widget? thumbnail;
  final Widget? quote;
  final String name, text;
  final Outgoing? pending;
  final VoidCallback? retry, discard;
  final VoidCallback? open, cancel;
  final Attachment? file;
  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final surface = context.chatColor(ChatColor.background);
    final label = readableOn(surface);
    final caption = ui.caption.copyWith(color: label.withValues(alpha: .72));
    final failed = pending?.state == Delivery.failed;
    final uploading = pending?.state == Delivery.uploading;
    final media = switch (pending?.file?.category) {
      FileCategory.image || FileCategory.video => true,
      _ => false,
    };
    final sending = pending != null && !failed && !uploading && !media;
    return Padding(
      // Keep both halves of the row gap inside the hover/selection and
      // location highlights without changing the total list height.
      padding: EdgeInsets.symmetric(vertical: showName ? 9 : 4),
      child: Column(
        children: [
          if (showDay)
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Text(dayLabel(time), style: caption),
            ),
          LayoutBuilder(
            builder: (context, constraints) => SizedBox(
              width: constraints.maxWidth,
              child: SwipeReply(
                onReply: actions?.reply == null
                    ? null
                    : () => actions!.reply!(actions!.message),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: mine
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.start,
                  children: [
                    if (!mine) ...[
                      if (showName) ?avatar else const SizedBox(width: 44),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: FractionallySizedBox(
                        widthFactor: 1,
                        alignment: mine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: mine
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [
                            if (showName)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!mine) ...[
                                      Flexible(
                                        child: Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: label,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                    ],
                                    Text(clockLabel(time), style: caption),
                                  ],
                                ),
                              ),
                            ?quote,
                            BubblePress(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onLongPressEnd: actions == null
                                    ? null
                                    : (details) => actions!.menu(
                                        context,
                                        details.globalPosition,
                                      ),
                                onSecondaryTapUp: actions == null
                                    ? null
                                    : (details) => actions!.menu(
                                        context,
                                        details.globalPosition,
                                      ),
                                child: switch ((
                                  thumbnail,
                                  file,
                                  pending?.file,
                                )) {
                                  (final Widget preview, _, _) => Semantics(
                                    button: true,
                                    label: file!.isSticker && !file!.isInvalid
                                        ? '查看表情'
                                        : '${file!.video ? '播放视频' : '查看图片'} ${file!.name}',
                                    child: GestureDetector(
                                      onTap: open,
                                      child: preview,
                                    ),
                                  ),
                                  (_, final Attachment attachment, _) =>
                                    FileCard(
                                      attachment.name,
                                      attachment.size,
                                      onTap: open,
                                      action: pending != null
                                          ? null
                                          : attachment.isInvalid
                                          ? '附件已失效'
                                          : '下载文件',
                                    ),
                                  (_, _, final PendingFile upload) when media =>
                                    MediaUploadBubble(
                                      progress: upload.progress,
                                      failed: failed,
                                      onCancel: uploading ? cancel : null,
                                      child: LocalMediaThumbnail(
                                        upload,
                                        key: ObjectKey(upload),
                                      ),
                                    ),
                                  (_, _, final PendingFile upload) => FileCard(
                                    upload.name,
                                    upload.size,
                                    progress: uploading
                                        ? upload.progress
                                        : null,
                                    action: uploading
                                        ? '上传中 ${(upload.progress * 100).floor()}%'
                                        : null,
                                    cancel: uploading ? cancel : null,
                                  ),
                                  _ => GestureDetector(
                                    onLongPress: failed ? retry : null,
                                    child: TextBubble(
                                      mine: mine,
                                      builder: (style) => mentions.render(
                                        context,
                                        text,
                                        style,
                                        toolbar: actions?.toolbar,
                                      ),
                                    ),
                                  ),
                                },
                              ),
                            ),
                            if (editedAt case final date?)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Tooltip(
                                  message:
                                      '${dayLabel(date)} ${clockLabel(date)} 编辑',
                                  child: Text('已编辑', style: caption),
                                ),
                              ),
                            if (failed)
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                alignment: WrapAlignment.end,
                                children: [
                                  Text(
                                    pending!.error ?? '未确认发送',
                                    style: ui.caption.copyWith(
                                      color: ui.danger,
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: retry,
                                    child: const Text('重试'),
                                  ),
                                  TrToolButton(
                                    LucideIcons.x,
                                    '移除待发消息',
                                    discard,
                                    size: 15,
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (mine && avatar != null) ...[
                      const SizedBox(width: 5),
                      SizedBox(
                        width: 44,
                        height: showName || sending ? 36 : 0,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (showName) avatar!,
                            if (sending)
                              Align(
                                alignment: showName
                                    ? Alignment.bottomLeft
                                    : Alignment.center,
                                child: Tooltip(
                                  message: '发送中…',
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: surface,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      LucideIcons.clock,
                                      color: caption.color,
                                      size: 14,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
