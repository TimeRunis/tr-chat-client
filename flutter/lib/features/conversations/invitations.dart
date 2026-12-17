import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import 'time_label.dart';
import '../chat/chat_avatar.dart';
import '../groups/join_requests.dart';

void showInbox(BuildContext context, ChatController chat) {
  chat.refreshInbox(reviews: true);
  showPanel(context: context, builder: (_) => InvitationInbox(chat));
}

String applicationStatus(Invitation invitation, String me) =>
    invitation.state != 'pending'
    ? '申请已结束，请重新发起'
    : invitation.invitee == me
    ? '对方已发来私聊申请，请在收件箱确认'
    : '私聊申请已发送，等待对方确认';

class InvitationInbox extends StatefulWidget {
  const InvitationInbox(this.chat, {super.key});
  final ChatController chat;
  @override
  State<InvitationInbox> createState() => _InvitationInboxState();
}

class _InvitationInboxState extends State<InvitationInbox> {
  String? busy, error;
  ChatController get chat => widget.chat;
  Future<void> decide(Invitation item, bool accept) async {
    setState(() {
      busy = item.id;
      error = null;
    });
    try {
      await chat.decide(item, accept);
      if (mounted && accept) Navigator.pop(context);
    } on ChatError catch (e) {
      error = e.code == 'INVITATION_CLOSED' ? '这条邀请已处理或失效' : e.message;
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Widget row(Invitation i) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      children: [
        Row(
          children: [
            if (i.group && i.inviterAvatarUrl == null)
              Avatar(i.title, icon: LucideIcons.usersRound, size: 42)
            else
              ChatAvatar(chat, i.inviter, i.inviterAvatarUrl, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i.group ? i.title : i.inviter,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    i.group ? '${i.inviter} 邀请你加入群聊' : '请求添加你为好友，开启私聊',
                    style: context.ui.caption,
                  ),
                ],
              ),
            ),
            if (i.created != null)
              Text(listLabel(i.created!), style: context.ui.caption),
          ],
        ),
        const SizedBox(height: 8),
        if (i.state != 'pending')
          Align(
            alignment: Alignment.centerRight,
            child: Text(switch (i.state) {
              'accepted' => '已同意',
              'declined' => '已拒绝',
              _ => '已失效',
            }, style: context.ui.caption),
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (busy == i.id) const Busy(),
              TextButton(
                onPressed: busy == null ? () => decide(i, false) : null,
                child: const Text('拒绝'),
              ),
              FilledButton(
                onPressed: busy == null ? () => decide(i, true) : null,
                style: FilledButton.styleFrom(minimumSize: const Size(80, 40)),
                child: const Text('同意'),
              ),
            ],
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) => PanelDialog(
      '收件箱',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelAnchor(
            builder: (source) => TextButton(
              onPressed: chat.localOnly
                  ? null
                  : () => showJoinRequests(source, chat),
              child: const Text('我的入群申请'),
            ),
          ),
          for (final group in chat.managedGroups)
            PanelAnchor(
              builder: (source) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Badge(
                  isLabelVisible: chat.groupsAwaitingReview.contains(
                    group.room.id,
                  ),
                  child: const Icon(LucideIcons.userRoundPlus, size: 20),
                ),
                title: Text(
                  group.room.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  chat.groupsAwaitingReview.contains(group.room.id)
                      ? '入群审批 · 有待处理申请'
                      : '入群审批',
                ),
                trailing: const Icon(LucideIcons.chevronRight, size: 18),
                onTap: () => showJoinRequests(source, chat, group),
              ),
            ),
          for (final text in chat.inboxNotices)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(text, style: context.ui.caption),
            ),
          if (error != null) ErrorLine(error!),
          if (chat.inboxError != null)
            ErrorLine(chat.inboxError!, retry: chat.refreshInbox),
          if (chat.inbox.isEmpty &&
              chat.inboxError == null &&
              chat.inboxNotices.isEmpty &&
              chat.managedGroups.isEmpty)
            if (chat.loadingInbox)
              const Busy()
            else
              const EmptyView(
                '暂无待处理事项',
                icon: LucideIcons.inbox,
                hint: '私聊申请、入群邀请和审批会显示在这里',
              ),
          if (chat.inbox.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .6,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: chat.inbox.length,
                itemBuilder: (_, index) => row(chat.inbox[index]),
                separatorBuilder: (_, _) => const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: Divider(),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
