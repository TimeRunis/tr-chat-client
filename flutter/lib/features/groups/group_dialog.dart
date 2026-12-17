import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../../ui/menu_row.dart';
import '../chat/people.dart';
import '../chat/chat_avatar.dart';
import 'history_policy.dart';
import 'friend_picker.dart';
import 'join_group.dart';
import 'join_requests.dart';
import 'group_files.dart';
import 'group_avatar.dart';

class GroupDialog extends StatefulWidget {
  const GroupDialog(this.chat, this.timeline, {super.key});
  final ChatController chat;
  final Timeline timeline;
  @override
  State<GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<GroupDialog> {
  ChatController get chat => widget.chat;
  Timeline get t => widget.timeline;
  late final title = TextEditingController(text: t.room.title);
  final userId = TextEditingController();
  bool busy = false;
  String? error, info;
  @override
  void initState() {
    super.initState();
    chat.refreshReviewBadge(t);
  }

  @override
  void dispose() {
    title.dispose();
    userId.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      await task();
    } on ChatError catch (e) {
      error = e.code == 'ALREADY_MEMBER' ? '此用户已在群聊中' : e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _leave() async {
    final action = t.room.owner ? '解散群聊' : '退出群聊';
    if (await confirm(
          context,
          '$action？',
          t.room.owner ? '所有成员将无法访问这个群聊。' : '重新加入后的可见历史按当时的群设置确定。',
          action,
        ) &&
        mounted) {
      await _run(() => chat.leave(t));
      if (mounted && !chat.repo.owns(t)) Navigator.pop(context);
    }
  }

  Widget _member(Person p) {
    final me = p.id == chat.me.id;
    final role = t.room.canChangeRole(p);
    final remove = t.room.canRemove(p);
    return Padding(
      padding: MenuRow.inset,
      child: Row(
        children: [
          if (me)
            SizedBox.square(
              dimension: 44,
              child: Center(
                child: ChatAvatar(
                  chat,
                  p.name,
                  chat.me.avatarUrl,
                  size: 32,
                  userId: p.id,
                ),
              ),
            )
          else
            PersonAvatar(chat, p, onMention: () => Navigator.pop(context, p)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              me ? '${p.name}（我）' : p.name,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(p.roleName, style: context.ui.caption),
          if (!chat.localOnly && !me && (role || remove))
            PopupMenuButton<String>(
              enabled: !busy,
              tooltip: '管理成员',
              icon: const Icon(LucideIcons.ellipsis, size: 18),
              itemBuilder: (_) => [
                if (role)
                  PopupMenuItem(
                    value: 'role',
                    child: Text(p.role == 'admin' ? '撤销管理员' : '设为管理员'),
                  ),
                if (remove)
                  const PopupMenuItem(value: 'remove', child: Text('移出群聊')),
              ],
              onSelected: (value) async {
                if (value == 'role') {
                  await _run(() => chat.setAdmin(t, p));
                } else if (await confirm(
                      context,
                      '移出群聊？',
                      '确认将 ${p.name} 移出群聊？',
                      '移出',
                    ) &&
                    mounted) {
                  await _run(() => chat.remove(t, p.id));
                }
              },
            )
          else
            const SizedBox(height: 46),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) {
      if (!chat.repo.owns(t)) {
        return const PanelDialog('群聊已不可用', Text('你已不在这个群聊中。'));
      }
      return PanelDialog(
        '群聊信息',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            GroupAvatar(chat, t),
            Row(
              children: [
                Expanded(
                  child: Text('群 ID  ${t.room.id}', style: context.ui.caption),
                ),
                ToolButton(LucideIcons.copy, '复制群 ID', () async {
                  await Clipboard.setData(ClipboardData(text: t.room.id));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('已复制群 ID')));
                  }
                }),
              ],
            ),
            if (!chat.localOnly && t.room.canManage) ...[
              TextField(
                controller: title,
                enabled: !busy,
                maxLength: 100,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: '群名称',
                  counterText: '',
                  suffixIcon: ToolButton(
                    LucideIcons.check,
                    '保存群名称',
                    title.text.trim().isEmpty ||
                            title.text.trim() == t.room.title
                        ? null
                        : () => _run(() => chat.rename(t, title.text.trim())),
                  ),
                ),
              ),
              TextField(
                controller: userId,
                keyboardType: TextInputType.number,
                enabled: !busy,
                onChanged: (_) => setState(() {
                  info = null;
                  error = null;
                }),
                decoration: InputDecoration(
                  hintText: '输入用户 ID 邀请成员',
                  suffixIcon: ToolButton(
                    LucideIcons.userPlus,
                    '邀请成员',
                    userId.text.trim().isEmpty
                        ? null
                        : () => _run(() async {
                            final user = await chat.lookup(userId.text);
                            if (!mounted) return;
                            await chat.invite(t, user.id);
                            if (mounted) {
                              userId.clear();
                              info = '已邀请 ${user.name} 加入群聊，等待对方确认';
                            }
                          }),
                  ),
                ),
              ),
              InviteFriend(
                chat,
                t.members,
                busy
                    ? null
                    : (p) => setState(() {
                        userId.text = p.id;
                        info = '已选择 ${p.name}，点击邀请成员发送邀请';
                        error = null;
                      }),
              ),
            ],
            if (error != null) ErrorLine(error!),
            if (info != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  info!,
                  style: context.ui.caption.copyWith(color: context.ui.success),
                ),
              ),
            if (busy) const LinearProgressIndicator(),
            if (!chat.localOnly && t.room.owner)
              HistorySetting(
                t.room.historyPolicy,
                busy ? null : (value) => _run(() => chat.setHistory(t, value)),
              ),
            if (!chat.localOnly && t.room.canManage) ...[
              JoinPolicySetting(
                t.room.openJoin,
                busy
                    ? null
                    : (open) async {
                        if (open &&
                            !await confirm(
                              context,
                              '允许直接加入？',
                              '知道群 ID 的用户可直接加入并查看群设置允许的历史消息。待审申请将被取消。',
                              '确认开放',
                            )) {
                          return;
                        }
                        if (mounted) {
                          await _run(() => chat.setJoinPolicy(t, open));
                        }
                      },
              ),
              PanelAnchor(
                builder: (source) => MenuRow(
                  '入群审批',
                  leading: Badge(
                    isLabelVisible: chat.groupsAwaitingReview.contains(
                      t.room.id,
                    ),
                    child: const Icon(LucideIcons.userRoundPlus, size: 20),
                  ),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: () => showJoinRequests(source, chat, t),
                ),
              ),
            ],
            MenuRow(
              '群文件',
              leading: const Icon(LucideIcons.folderOpen, size: 20),
              trailing: const Icon(LucideIcons.chevronRight, size: 18),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => GroupFiles(chat, t)),
              ),
            ),
            Padding(
              padding: MenuRow.inset,
              child: Text(
                '群成员 · ${t.members.length}',
                style: context.ui.caption,
              ),
            ),
            for (final p in t.members) _member(p),
            if (!chat.localOnly) ...[
              const Divider(),
              TextButton(
                onPressed: busy ? null : _leave,
                style: TextButton.styleFrom(foregroundColor: context.ui.danger),
                child: Text(t.room.owner ? '解散群聊' : '退出群聊'),
              ),
            ],
          ],
        ),
      );
    },
  );
}
