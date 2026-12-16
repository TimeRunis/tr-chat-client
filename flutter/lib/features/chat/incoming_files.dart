import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../application/chat_controller.dart';
import '../../application/incoming_files.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import 'attachment_confirmation.dart';
import 'recipient_picker.dart';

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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('登录后选择会话发送文件'),
            action: SnackBarAction(label: '取消发送', onPressed: inbox.clear),
          ),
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法读取分享的文件，请检查权限或重新选择文件')));
      return;
    }
    final recipient = await showPanel<Timeline>(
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
    final original = await showPanel<bool>(
      context: context,
      builder: (_) => AttachmentConfirmation(recipient.room.title, paths),
    );
    if (!mounted || original == null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!chat.canSend(recipient)) {
      messenger.showSnackBar(const SnackBar(content: Text('此会话已无法发送文件')));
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
