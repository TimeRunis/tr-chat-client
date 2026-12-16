import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../application/chat_controller.dart';
import '../../application/incoming_files.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import 'attachment_confirmation.dart';
import 'chat_avatar.dart';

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
      builder: (_) => _ChooseRecipient(chat, paths),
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

class _ChooseRecipient extends StatefulWidget {
  const _ChooseRecipient(this.chat, this.paths);
  final ChatController chat;
  final List<String> paths;
  @override
  State<_ChooseRecipient> createState() => _ChooseRecipientState();
}

class _ChooseRecipientState extends State<_ChooseRecipient> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final paths = widget.paths;
    return PanelDialog(
      '发送到',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${p.basename(paths.first)}${paths.length > 1 ? " 等 ${paths.length} 个文件" : ""}',
            style: context.ui.caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索会话',
            ),
            onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .4).clamp(
              168.0,
              360.0,
            ),
            child: ListenableBuilder(
              listenable: chat,
              builder: (context, _) {
                final rooms =
                    chat.repo.rooms.values
                        .where(
                          (t) =>
                              chat.canSend(t) &&
                              t.room.title.toLowerCase().contains(query),
                        )
                        .toList()
                      ..sort(
                        (a, b) => b.room.activeAt.compareTo(a.room.activeAt),
                      );
                if (rooms.isEmpty) {
                  if (chat.syncing) return const Center(child: Busy());
                  return Center(
                    child: Text(
                      chat.localOnly ? '连接服务器后可发送' : '没有可发送的会话',
                      style: context.ui.caption,
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: rooms.length,
                  itemBuilder: (context, index) {
                    final t = rooms[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: ChatAvatar.conversation(chat, t.room),
                      title: Text(
                        t.room.title,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${t.room.group ? "群聊" : "私聊"} · ${t.room.group ? t.room.id : t.room.peer?.id ?? t.room.id}',
                        style: context.ui.caption,
                      ),
                      onTap: () => Navigator.pop(context, t),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
