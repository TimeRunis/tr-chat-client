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
    required this.onMention,
  });
  final Person person;
  final ChatController chat;
  final VoidCallback onMention;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '${person.name}的头像',
    hint: '点击查看用户详情，长按提及',
    button: true,
    child: PanelAnchor(
      builder: (source) => InkWell(
        customBorder: const CircleBorder(),
        onTap: () => UserDetails.show(source, chat, person),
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
    ),
  );
}

class UserDetails extends StatefulWidget {
  const UserDetails(this.chat, this.person, {super.key});
  final ChatController chat;
  final Person person;

  static Future<void> show(
    BuildContext context,
    ChatController chat,
    Person person,
  ) => showPanel<void>(
    context: context,
    builder: (_) => UserDetails(chat, person),
  );
  @override
  State<UserDetails> createState() => _UserDetailsState();
}

class _UserDetailsState extends State<UserDetails> {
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final chat = widget.chat;
      final direct = chat.repo.rooms.values
          .where((t) => !t.room.group && t.room.peer?.id == widget.person.id)
          .firstOrNull;
      final person = direct?.room.peer ?? widget.person;
      final pending = chat.sentInvitations.containsValue(person.id);
      final online = chat.isOnline(person.id);
      return PanelDialog(
        '用户详情',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: ChatAvatar(
                chat,
                person.name,
                person.avatarUrl,
                userId: person.id,
                size: 76,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              person.name,
              style: context.ui.title,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'ID ${person.id}  ·  ${chat.localOnly
                  ? '连接已断开'
                  : online
                  ? '在线'
                  : '离线'}',
              textAlign: TextAlign.center,
              style: context.ui.caption,
            ),
            const SizedBox(height: 22),
            if (error != null) ErrorLine(error!),
            if (direct != null)
              FilledButton.icon(
                icon: const Icon(LucideIcons.messageCircle, size: 18),
                onPressed: () {
                  final navigator = Navigator.of(context);
                  if (chat.active != direct && chat.repo.owns(direct)) {
                    navigator.popUntil((route) => route.isFirst);
                    chat.select(direct.room.id);
                  } else {
                    navigator.pop();
                  }
                },
                label: Text(chat.active == direct ? '返回私聊' : '进入私聊'),
              )
            else if (person.id != chat.me.id)
              FilledButton.icon(
                icon: const Icon(LucideIcons.userPlus, size: 18),
                onPressed: busy || chat.localOnly || pending ? null : submit,
                label: Text(
                  pending
                      ? '等待对方确认'
                      : busy
                      ? '正在申请…'
                      : '申请私聊',
                ),
              ),
          ],
        ),
      );
    },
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
