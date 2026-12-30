import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/incoming_files.dart';
import '../../domain/timeline.dart';
import 'attachment_confirmation.dart';
import 'recipient_picker.dart';

import '../../ui/feedback.dart';

class IncomingFileHost extends StatefulWidget {
  const IncomingFileHost(
    this.inbox,
    this.chat, {
    super.key,
    required this.child,
  });
  final IncomingFiles inbox;
  final ChatController? chat;
  final Widget child;

  @override
  State<IncomingFileHost> createState() => _IncomingFileHostState();
}

class _IncomingFileHostState extends State<IncomingFileHost> {
  bool busy = false;

  @override
  void initState() {
    super.initState();
    widget.inbox.addListener(schedule);
    schedule();
  }

  void schedule() {
    if (busy || !widget.inbox.hasFiles) return;
    busy = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final chat = widget.chat;
      final inbox = widget.inbox;
      if (chat == null) {
        busy = false;
        showFeedback(
          context,
          '登录后选择会话发送文件',
          action: SnackBarAction(label: '取消发送', onPressed: inbox.clear),
        );
        return;
      }
      while (mounted && !chat.closed && inbox.hasFiles) {
        final paths = inbox.take();
        try {
          await present(chat, paths);
        } finally {
          await IncomingFiles.release(paths);
        }
      }
      busy = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> present(ChatController chat, List<String> paths) async {
    if (paths.isEmpty) {
      showFeedback(context, '无法读取分享的文件，请检查权限或重新选择文件');
      return;
    }
    final recipient = await showTrPanel<Timeline>(
      context: context,
      builder: (ctx) => RecipientPicker(
        chat,
        title: '发送到',
        preview:
            '${p.basename(paths.first)}${paths.length > 1 ? " 等 ${paths.length} 个文件" : ""}',
        onSelected: (t) => Navigator.pop(ctx, t),
      ),
    );
    if (!mounted || recipient == null || !chat.canSend(recipient)) return;
    final original = await showTrPanel<bool>(
      context: context,
      builder: (_) => AttachmentConfirmation(recipient.room.title, paths),
    );
    if (!mounted || original == null) return;
    if (!chat.canSend(recipient)) {
      showFeedback(context, '此会话已无法发送文件');
      return;
    }
    final sent = await sendPaths(
      context,
      chat,
      recipient,
      paths,
      original,
      current: () => mounted && chat.canSend(recipient),
    );
    if (sent && mounted && ModalRoute.isCurrentOf(context) == true) {
      chat.select(recipient.room.id);
    }
  }

  @override
  void dispose() {
    widget.inbox.removeListener(schedule);
    if (widget.chat != null) widget.inbox.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
