import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../conversations/invitations.dart';
import 'chat_avatar.dart';

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(
    this.chat,
    this.person, {
    super.key,
    required this.onTap,
    required this.onMention,
  });
  final Person person;
  final ChatController chat;
  final VoidCallback onTap, onMention;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '${person.name}的头像',
    hint: '点击查看私聊，长按提及',
    button: true,
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      onLongPress: onMention,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: ChatAvatar(
            chat,
            person.name,
            person.avatarUrl,
            size: 32,
            userId: person.id,
          ),
        ),
      ),
    ),
  );
}

class FriendDialog extends StatefulWidget {
  const FriendDialog(this.chat, this.person, {super.key, required this.direct});
  final ChatController chat;
  final Person person;
  final bool direct;
  @override
  State<FriendDialog> createState() => _FriendDialogState();
}

class _FriendDialogState extends State<FriendDialog> {
  final id = ChatApi.newId();
  bool busy = false;
  String? error;
  Future<void> submit() async {
    final chat = widget.chat;
    setState(() => busy = true);
    try {
      final result = await chat.create(requestId: id, peer: widget.person.id);
      if (!mounted) return;
      Navigator.pop(context);
      if (result != null) {
        if (result.state == 'pending' && result.invitee == chat.me.id) {
          showInbox(context, chat);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(applicationStatus(result, chat.me.id))),
          );
        }
      }
    } on ChatError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PanelDialog(
    widget.direct ? '私聊' : '加好友',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ChatAvatar(
            widget.chat,
            widget.person.name,
            widget.person.avatarUrl,
            userId: widget.person.id,
            size: 60,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.person.name,
          style: context.ui.title,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          widget.direct ? '你们已是好友' : '对方同意后即可私聊，已有私聊会直接打开。',
          textAlign: TextAlign.center,
          style: context.ui.caption,
        ),
        if (error != null) ErrorLine(error!),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy
              ? null
              : widget.direct
              ? () => Navigator.pop(context)
              : submit,
          child: Text(
            widget.direct
                ? '返回私聊'
                : busy
                ? '正在申请…'
                : '发起私聊',
          ),
        ),
      ],
    ),
  );
}

class MentionPicker extends StatefulWidget {
  const MentionPicker(this.chat, this.timeline, {super.key});
  final ChatController chat;
  final Timeline timeline;
  @override
  State<MentionPicker> createState() => _MentionPickerState();
}

class _MentionPickerState extends State<MentionPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final t = widget.timeline;
      final people = t.room.group
          ? t.members
          : [t.room.peer ?? Person('', t.room.title)];
      final candidates = people
          .where(
            (p) =>
                p.id != widget.chat.me.id &&
                p.name.toLowerCase().contains(query),
          )
          .toList();
      return PanelDialog(
        '选择要 @ 的人',
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '搜索昵称',
                prefixIcon: Icon(LucideIcons.search, size: 18),
              ),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 12),
            if (candidates.isEmpty)
              EmptyView(
                query.isEmpty ? '暂无其他成员' : '没有匹配的成员',
                icon: LucideIcons.usersRound,
                action: t.room.group && query.isEmpty
                    ? TextButton(
                        onPressed: () => widget.chat.roster(t),
                        child: const Text('刷新成员'),
                      )
                    : null,
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .36,
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (context, index) {
                    final p = candidates[index];
                    return ListTile(
                      leading: ChatAvatar(
                        widget.chat,
                        p.name,
                        p.avatarUrl,
                        userId: p.id,
                      ),
                      title: Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: t.room.group
                          ? Text(p.roleName, style: context.ui.caption)
                          : null,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      onTap: () => Navigator.pop(context, p),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    },
  );
}
