import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';
import '../chat/chat_avatar.dart';

Future<void> showJoinRequests(
  BuildContext context,
  ChatController chat, [
  Timeline? group,
]) => showPanel<void>(context: context, builder: (_) => _Requests(chat, group));

class _Requests extends StatefulWidget {
  const _Requests(this.chat, this.group);
  final ChatController chat;
  final Timeline? group;
  @override
  State<_Requests> createState() => _RequestsState();
}

class _RequestsState extends State<_Requests> {
  ChatController get chat => widget.chat;
  Timeline? get group => widget.group;
  bool get allowed =>
      !chat.localOnly &&
      (group == null || (chat.repo.owns(group!) && group!.room.canManage));
  bool loading = false, busy = false;
  String? error;
  List<JoinRequest> items = [];
  int revision = -1;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    chat.addListener(check);
    load();
  }

  @override
  void dispose() {
    chat.removeListener(check);
    super.dispose();
  }

  void check() {
    if (!allowed) {
      generation++;
      revision = -1;
      setState(() => items = []);
    } else if (revision != chat.joinRevision) {
      load();
    }
  }

  Future<void> load() async {
    if (!allowed) return;
    revision = chat.joinRevision;
    final current = ++generation;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final next = await chat.joinRequests(group);
      if (current == generation) items = next;
    } on ChatError catch (e) {
      if (current == generation) error = e.message;
    } finally {
      if (mounted && current == generation) setState(() => loading = false);
    }
  }

  Future<void> decide(JoinRequest item, bool approve) async {
    final action = approve ? '通过' : '拒绝';
    String note = '';
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: context.dialogMotion,
      builder: (ctx) => AlertDialog(
        title: Text('$action ${item.applicant.name} 的入群申请？'),
        content: TextField(
          maxLength: 256,
          onChanged: (v) => note = v,
          decoration: const InputDecoration(hintText: '审批备注（申请人可见）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('确认$action'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || !allowed) return;
    setState(() => busy = true);
    try {
      await chat.review(group!, item, approve, note);
    } on ChatError catch (e) {
      if (e.status == 409 && mounted) await load();
      error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget row(JoinRequest item) {
    final person = item.applicant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (group != null) ...[
              ChatAvatar(chat, person.name, person.avatarUrl),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                group == null ? item.title : person.name,
                style: context.ui.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(item.label, style: context.ui.caption),
          ],
        ),
        Text(
          group == null ? '群 ID  ${item.groupId}' : '用户 ID  ${person.id}',
          style: context.ui.caption,
        ),
        if (item.message.isNotEmpty) Text(item.message),
        if (item.remark.isNotEmpty) Text('审批备注  ${item.remark}'),
        if (group != null)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: busy ? null : () => decide(item, false),
                child: const Text('拒绝'),
              ),
              TextButton(
                onPressed: busy ? null : () => decide(item, true),
                child: const Text('通过'),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PanelDialog(
    group == null ? '我的入群申请' : '入群审批',
    !allowed
        ? const Text('当前无法查看申请')
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null) ErrorLine(error!, retry: load),
              if (loading || busy) const LinearProgressIndicator(),
              if (items.isEmpty && !loading && error == null)
                Text(group == null ? '暂无入群申请记录' : '暂无待审申请'),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .55,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  itemBuilder: (_, i) => row(items[i]),
                  separatorBuilder: (_, _) => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(),
                  ),
                ),
              ),
            ],
          ),
  );
}
