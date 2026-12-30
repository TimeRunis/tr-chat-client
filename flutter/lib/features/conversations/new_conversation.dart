import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../groups/history_policy.dart';
import '../groups/friend_picker.dart';
import '../groups/join_group.dart';
import 'start_direct.dart';

import '../../ui/feedback.dart';

class NewConversation extends StatefulWidget {
  const NewConversation(this.chat, {super.key});
  final ChatController chat;
  @override
  State<NewConversation> createState() => _NewConversationState();
}

class _NewConversationState extends State<NewConversation> {
  int tab = 0;
  bool busy = false, openJoin = false;
  final userId = TextEditingController(), title = TextEditingController();
  final people = <Person>[];
  HistoryPolicy policy = allHistory;
  String? error;
  String id = ChatApi.newId();
  @override
  void dispose() {
    userId.dispose();
    title.dispose();
    super.dispose();
  }

  Future<void> submit({bool addOnly = false}) async {
    if (busy) return;
    final who = userId.text.trim();
    if (addOnly && who.isEmpty) {
      setState(() => error = '请填写对方的用户 ID');
      return;
    }
    if (!addOnly && title.text.trim().isEmpty) {
      setState(() => error = '请填写群名称');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (who.isNotEmpty) {
        final user = await widget.chat.lookup(who);
        if (!mounted) return;
        if (!people.any((p) => p.id == user.id)) people.add(user);
        userId.clear();
        if (addOnly) return;
      }
      await widget.chat.create(
        requestId: id,
        title: title.text.trim(),
        historyPolicy: policy,
        openJoin: openJoin,
        members: people.map((p) => p.id).toList(),
      );
      if (mounted && people.isNotEmpty) {
        showFeedback(context, '群聊已创建，等待成员确认邀请');
      }
      if (mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TrPanelDialog(
    '新建会话',
    TrColumn(
      padding: EdgeInsets.zero,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrTabs(const ['私聊', '群聊', '加入群聊'], tab, (v) {
          if (!busy) {
            setState(() {
              if (tab != v) userId.clear();
              tab = v;
              error = null;
              id = ChatApi.newId();
            });
          }
        }),
        if (tab == 0)
          StartDirect(widget.chat)
        else if (tab == 2)
          JoinGroup(widget.chat)
        else ...[
          TextField(
            controller: title,
            enabled: !busy,
            onChanged: (_) => id = ChatApi.newId(),
            maxLength: 100,
            decoration: const InputDecoration(hintText: '群名称', counterText: ''),
          ),
          TextField(
            controller: userId,
            keyboardType: TextInputType.number,
            enabled: !busy,
            onChanged: (_) => id = ChatApi.newId(),
            onSubmitted: (_) => submit(addOnly: true),
            decoration: InputDecoration(
              hintText: '受邀成员用户 ID（选填）',
              prefixIcon: const Icon(LucideIcons.search, size: 18),
              suffixIcon: TrToolButton(
                LucideIcons.plus,
                '加入邀请名单',
                () => submit(addOnly: true),
              ),
            ),
          ),
          InviteFriend(
            widget.chat,
            people,
            busy
                ? null
                : (p) => setState(() {
                    if (!people.any((item) => item.id == p.id)) people.add(p);
                    id = ChatApi.newId();
                  }),
          ),
          if (people.isNotEmpty)
            Wrap(
              spacing: context.trAdaptive.space(6),
              children: [
                for (final person in people)
                  InputChip(
                    label: Text(person.name),
                    onDeleted: busy
                        ? null
                        : () => setState(() {
                            people.remove(person);
                            id = ChatApi.newId();
                          }),
                  ),
              ],
            )
          else
            Text('也可以在建群后邀请成员', style: context.ui.caption),
          HistorySetting(
            policy,
            busy
                ? null
                : (value) => setState(() {
                    policy = value;
                    id = ChatApi.newId();
                  }),
          ),
          JoinPolicySetting(
            openJoin,
            busy
                ? null
                : (v) => setState(() {
                    openJoin = v;
                    id = ChatApi.newId();
                  }),
          ),
          if (error != null) TrErrorLine(error!),
          FilledButton(
            onPressed: busy ? null : submit,
            child: busy ? const TrBusy() : const Text('创建群聊'),
          ),
        ],
      ],
    ),
  );
}
