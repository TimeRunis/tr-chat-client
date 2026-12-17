import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/external_share.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/file_card.dart';
import '../../ui/theme.dart';
import 'recipient_picker.dart';

Future<void> showForwardMessage(
  BuildContext context,
  ChatController chat,
  Timeline source,
  ForwardSource message,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final target = await showPanel<Timeline>(
    context: context,
    builder: (_) => _ForwardMessage(chat, source, message),
  );
  if (target == null || chat.closed) return;
  String feedback;
  try {
    await chat.forwardMessage(source, message, target);
    feedback = '已转发给 ${target.room.title}';
  } on ChatError catch (e) {
    feedback = e.message;
  }
  if (chat.closed) return;
  if (message is GroupFile && messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(feedback)));
  } else {
    chat.inform(feedback);
  }
}

Future<Timeline?> chooseBatchRecipient(
  BuildContext context,
  ChatController chat,
  Timeline source,
  List<Message> messages,
) => showPanel<Timeline>(
  context: context,
  builder: (_) =>
      _ForwardMessage(chat, source, messages.first, batch: messages),
);

class _ForwardMessage extends StatefulWidget {
  const _ForwardMessage(this.chat, this.source, this.message, {this.batch});
  final List<Message>? batch;
  final ChatController chat;
  final Timeline source;
  final ForwardSource message;

  @override
  State<_ForwardMessage> createState() => _ForwardMessageState();
}

class _ForwardMessageState extends State<_ForwardMessage> {
  Timeline? recipient;
  bool sharing = false;
  String? shareError;

  Future<void> share(BuildContext button) async {
    if (sharing ||
        widget.chat.forwardError(widget.source, widget.message) != null) {
      return;
    }
    final box = button.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      sharing = true;
      shareError = null;
    });
    try {
      final opened = await shareExternally(
        widget.chat,
        widget.source,
        widget.message,
        origin: origin,
        active: () => mounted && ModalRoute.isCurrentOf(context) == true,
      );
      if (opened && mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    } on ChatError catch (e) {
      shareError = e.message;
    } catch (_) {
      shareError = '无法打开系统分享，请稍后重试';
    } finally {
      if (mounted) setState(() => sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final chat = widget.chat;
      final message = widget.message;
      final batch = widget.batch;
      final error = (batch ?? <ForwardSource>[message])
          .map((m) => chat.forwardError(widget.source, m))
          .whereType<String>()
          .firstOrNull;
      if (error != null) return PanelDialog('转发', ErrorLine(error));
      final external = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Builder(
            builder: (button) => TextButton.icon(
              onPressed: sharing ? null : () => share(button),
              icon: const Icon(LucideIcons.share2, size: 18),
              label: Text(sharing ? '正在准备分享…' : '转发到其他应用'),
            ),
          ),
          if (shareError case final hint?) ErrorLine(hint),
        ],
      );
      final file = message.file;
      final target = recipient;
      if (target == null) {
        return RecipientPicker(
          chat,
          title: '转发到',
          preview: batch != null
              ? '按时间顺序逐条转发 ${batch.length} 条消息'
              : file == null
              ? message.forwardText
              : '${file.name} · ${readableSize(file.size)}',
          onSelected: (t) {
            if (!sharing) setState(() => recipient = t);
          },
          extra: batch == null ? external : null,
        );
      }
      final available = chat.canSend(target);
      return PanelDialog(
        '确认转发',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RecipientTile(chat, target),
            const SizedBox(height: 8),
            if (batch != null)
              Text('将按时间顺序逐条发送 ${batch.length} 条消息')
            else if (file != null)
              FileCard(
                file.name,
                file.size,
                icon: file.image
                    ? LucideIcons.image
                    : file.video
                    ? LucideIcons.video
                    : LucideIcons.file,
              )
            else
              Container(
                decoration: BoxDecoration(
                  color: context.ui.canvas,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.ui.line),
                ),
                padding: const EdgeInsets.all(14),
                child: Text(
                  message.forwardText,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (file?.isInvalid == true ||
                widget.source.changedAt(message.seq)?.file?.isInvalid == true)
              Text('附件已失效，将尝试从本机缓存重新上传', style: context.ui.caption),
            if (!available)
              ErrorLine(
                chat.localOnly ? ChatController.disconnected : '此会话已无法发送消息',
              ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(() => recipient = null),
                  child: const Text('重新选择'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: available
                      ? () => Navigator.pop(context, target)
                      : null,
                  child: const Text('发送'),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
