import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../groups/history_policy.dart';
import '../groups/join_group.dart';
import 'invitations.dart';

class NewConversation extends StatefulWidget {
  const NewConversation(this.chat, {super.key});
  final ChatController chat;
  @override
  State<NewConversation> createState() => _NewConversationState();
}

class _NewConversationState extends State<NewConversation> {
  int tab = 0;
  bool get group => tab == 1;
  bool busy = false, openJoin = false;
  final account = TextEditingController(), title = TextEditingController();
  final people = <Person>[];
  HistoryPolicy policy = allHistory;
  String? error;
  String id = ChatApi.newId();
  @override
  void dispose() {
    account.dispose();
    title.dispose();
    super.dispose();
  }

  Future<void> submit({bool addOnly = false}) async {
    if (busy) return;
    final who = account.text.trim();
    if ((!group || addOnly) && who.isEmpty) {
      setState(() => error = '请填写对方账号');
      return;
    }
    if (group && !addOnly && title.text.trim().isEmpty) {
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
        if (group) {
          if (!people.any((p) => p.id == user.id)) people.add(user);
          account.clear();
          if (addOnly) return;
        } else {
          final pending = await widget.chat.create(
            requestId: id,
            peer: user.id,
          );
          if (mounted && pending != null) {
            final message = applicationStatus(pending, widget.chat.me.id);
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(message)));
          }
        }
      }
      if (group) {
        await widget.chat.create(
          requestId: id,
          title: title.text.trim(),
          historyPolicy: policy,
          openJoin: openJoin,
          members: people.map((p) => p.id).toList(),
        );
        if (mounted && people.isNotEmpty) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('群聊已创建，等待成员确认邀请')));
        }
      }
      if (mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PanelDialog(
    '新建会话',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Tabs(const ['私聊', '群聊', '加入群聊'], tab, (v) {
          if (!busy) {
            setState(() {
              tab = v;
              error = null;
              id = ChatApi.newId();
            });
          }
        }),
        const SizedBox(height: 16),
        if (tab == 2)
          JoinGroup(widget.chat)
        else ...[
          if (group) ...[
            TextField(
              controller: title,
              enabled: !busy,
              onChanged: (_) => id = ChatApi.newId(),
              maxLength: 100,
              decoration: const InputDecoration(
                hintText: '群名称',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            autofocus: !group,
            controller: account,
            enabled: !busy,
            onChanged: (_) => id = ChatApi.newId(),
            onSubmitted: (_) => submit(addOnly: group),
            decoration: InputDecoration(
              hintText: group ? '受邀成员账号（选填）' : '对方的完整账号',
              prefixIcon: const Icon(LucideIcons.search, size: 18),
              suffixIcon: group
                  ? ToolButton(
                      LucideIcons.plus,
                      '加入邀请名单',
                      () => submit(addOnly: true),
                    )
                  : null,
            ),
          ),
          if (group && people.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 6,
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
              ),
            ),
          if (group && people.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('也可以在建群后邀请成员', style: context.ui.caption),
            ),
          if (group)
            HistorySetting(
              policy,
              busy
                  ? null
                  : (value) => setState(() {
                      policy = value;
                      id = ChatApi.newId();
                    }),
            ),
          if (group)
            JoinPolicySetting(
              openJoin,
              busy
                  ? null
                  : (v) => setState(() {
                      openJoin = v;
                      id = ChatApi.newId();
                    }),
            ),
          if (error != null) ErrorLine(error!),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: busy ? null : submit,
            child: busy ? const Busy() : Text(group ? '创建群聊' : '发起私聊'),
          ),
        ],
      ],
    ),
  );
}
