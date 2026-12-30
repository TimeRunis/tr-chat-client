import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/zoom_image.dart';
import '../../ui/bubble_menu.dart';
import '../conversations/invitations.dart';
import 'chat_avatar.dart';

import '../../ui/feedback.dart';

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(
    this.chat,
    this.person, {
    super.key,
    required this.onMention,
  });
  final Person person;
  final ChatController chat;
  final VoidCallback? onMention;

  Future<void> menu(BuildContext source, Offset position) async {
    final mention = onMention;
    if (mention == null) return;
    await showBubbleMenu<void>(
      source,
      position,
      (choose) => [
        (
          label: '@${person.name}',
          icon: LucideIcons.atSign,
          danger: false,
          onTap: () {
            choose(null);
            mention();
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${person.name}的头像',
    hint: onMention == null ? '点击查看用户详情' : '点击查看用户详情，长按或右键提及',
    button: true,
    child: TrPanelAnchor(
      builder: (source) => GestureDetector(
        onSecondaryTapUp: onMention == null
            ? null
            : (event) => menu(source, event.globalPosition),
        child: InkWell(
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
                userId: onMention == null ? null : person.id,
              ),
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
  ) => showTrPanel<void>(
    context: context,
    builder: (_) => UserDetails(chat, person),
  );
  @override
  State<UserDetails> createState() => _UserDetailsState();
}

class _UserDetailsState extends State<UserDetails> {
  final id = ChatApi.newId();
  bool busy = false;
  bool deleting = false;
  String? error;

  Future<void> remove(Timeline direct) async {
    final readOnly = direct.room.readOnly;
    final name = direct.room.title;
    final agreed = await showTrConfirm(
      context,
      '删除与「$name」的私聊？',
      readOnly
          ? '此会话将从你的会话列表中移除，待处理的私聊申请也会取消。'
          : '将解除私聊关系并永久清空双方的云端聊天记录和附件。重新添加后也无法恢复。对方仍能查看已缓存的内容。',
      '确认删除',
    );
    if (!agreed || !mounted) return;
    setState(() {
      deleting = true;
      error = null;
    });
    try {
      await widget.chat.deleteDirect(direct);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    } on ChatError catch (e) {
      if (!mounted) return;
      setState(() {
        deleting = false;
        error = e.message;
      });
    }
  }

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
          showFeedback(context, applicationStatus(result, chat.me.id));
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
      final avatar = person.avatarUrl ?? widget.person.avatarUrl;
      final readOnly = direct?.room.readOnly == true;
      final pending = chat.sentInvitations.containsValue(person.id);
      final online = chat.isOnline(person.id);
      return TrPanelDialog(
        '用户详情',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: TrPanelAnchor(
                builder: (anchor) => InkWell(
                  customBorder: const CircleBorder(),
                  onTap: avatar == null
                      ? null
                      : () => showTrPanel<void>(
                          context: anchor,
                          builder: (_) => _AvatarPreview(chat, avatar),
                        ),
                  child: Semantics(
                    label: avatar == null ? person.name : '查看用户头像',
                    excludeSemantics: true,
                    button: avatar != null,
                    child: ChatAvatar(
                      chat,
                      person.name,
                      avatar,
                      userId: readOnly ? null : person.id,
                      size: 76,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TrText(
              person.name,
              style: context.ui.title,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'ID ${person.id}  ·  ${readOnly
                  ? '私聊只读'
                  : chat.localOnly
                  ? '连接已断开'
                  : online
                  ? '在线'
                  : '离线'}',
              textAlign: TextAlign.center,
              style: context.ui.caption,
            ),
            const SizedBox(height: 22),
            if (error != null) TrErrorLine(error!),
            if (direct != null && !readOnly)
              FilledButton.icon(
                icon: const Icon(LucideIcons.messageCircle, size: 18),
                onPressed: deleting
                    ? null
                    : () {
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
                onPressed: busy || deleting || chat.localOnly || pending
                    ? null
                    : submit,
                label: Text(
                  pending
                      ? '等待对方确认'
                      : busy
                      ? '正在申请…'
                      : readOnly
                      ? '重新申请私聊'
                      : '申请私聊',
                ),
              ),
            if (direct != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: context.ui.danger),
                icon: const Icon(LucideIcons.trash2, size: 17),
                onPressed: busy || deleting || chat.localOnly
                    ? null
                    : () => remove(direct),
                label: Text(deleting ? '正在删除…' : '删除私聊'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _AvatarPreview extends StatefulWidget {
  const _AvatarPreview(this.chat, this.url);
  final ChatController chat;
  final String url;
  @override
  State<_AvatarPreview> createState() => _AvatarPreviewState();
}

class _AvatarPreviewState extends State<_AvatarPreview> {
  late var photo = widget.chat.avatar(widget.url);
  @override
  Widget build(BuildContext context) => TrPanelDialog(
    '用户头像',
    AspectRatio(
      aspectRatio: 1,
      child: FutureBuilder(
        future: photo,
        builder: (_, result) {
          if (result.hasError) {
            return TrErrorLine(
              '无法加载头像',
              retry: () =>
                  setState(() => photo = widget.chat.avatar(widget.url)),
            );
          }
          if (!result.hasData) return const TrBusy();
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ZoomImage(
              onZoom: (_) {},
              child: Image.memory(
                result.data!,
                width: double.infinity,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('无法预览头像'),
              ),
            ),
          );
        },
      ),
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
      return TrPanelDialog(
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
              TrEmptyView(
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
                    return TrRow(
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
