import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../../ui/menu_row.dart';
import 'join_requests.dart';

class JoinGroup extends StatefulWidget {
  const JoinGroup(this.chat, {super.key});
  final ChatController chat;
  @override
  State<JoinGroup> createState() => _JoinGroupState();
}

class _JoinGroupState extends State<JoinGroup> {
  String id = '', note = '', requestId = ChatApi.newId();
  GroupInfo? group;
  String? error;
  bool busy = false, sent = false;
  int revision = -1;

  @override
  void initState() {
    super.initState();
    revision = widget.chat.joinRevision;
    widget.chat.addListener(refreshPending);
  }

  @override
  void dispose() {
    widget.chat.removeListener(refreshPending);
    super.dispose();
  }

  Future<void> refreshPending() async {
    final chat = widget.chat;
    if (chat.localOnly || revision == chat.joinRevision) return;
    final current = revision = chat.joinRevision;
    final previous = group;
    if (busy || previous == null || !(sent || previous.pending)) return;
    try {
      final next = await chat.findGroup(previous.id);
      if (!mounted || previous != group || current != revision) return;
      setState(() {
        group = next;
        sent = false;
        note = '';
        requestId = ChatApi.newId();
        error = null;
      });
    } on ChatError catch (e) {
      if (!mounted || previous != group || current != revision) return;
      if (e.status == 404) setState(() => error = '群聊已不可用');
    }
  }

  Future<void> submit() async {
    if (busy) return;
    final match = group;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (match == null) {
        group = await widget.chat.findGroup(id);
        return;
      }
      if (match.joined) {
        await widget.chat.openJoinedGroup(match.id);
      } else {
        if (match.pending || sent) return;
        final result = await widget.chat.joinGroup(match, requestId, note);
        if (result.state == 'pending') {
          sent = true;
          return;
        }
        if (result.state != 'approved' || result.membership == null) {
          group = null;
          requestId = ChatApi.newId();
          error = '此次申请已结束，请重新查找群聊';
          return;
        }
      }
      if (mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      error = e.status == 404 ? '未找到这个群聊，请检查群 ID' : e.message;
      if (e.status == 409) {
        group = null;
        requestId = ChatApi.newId();
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final match = group;
    final pending = sent || match?.pending == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          autofocus: true,
          enabled: !busy,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(19),
          ],
          decoration: const InputDecoration(hintText: '输入群 ID'),
          onChanged: (v) => setState(() {
            id = v;
            group = null;
            sent = false;
            note = '';
            error = null;
            requestId = ChatApi.newId();
          }),
          onSubmitted: (_) {
            if (group == null) submit();
          },
        ),
        if (match != null) ...[
          const SizedBox(height: 18),
          Text(match.title, style: context.ui.title),
          const SizedBox(height: 6),
          Text(
            pending
                ? '已提交入群申请，等待管理员审批'
                : match.joined
                ? '你已加入该群聊'
                : match.open
                ? '无需审批，可直接加入'
                : '需群主或管理员审批',
            style: context.ui.caption,
          ),
          if (!pending && !match.joined && !match.open) ...[
            const SizedBox(height: 12),
            TextField(
              enabled: !busy,
              maxLength: 256,
              decoration: const InputDecoration(hintText: '申请留言（选填）'),
              onChanged: (v) {
                note = v;
                requestId = ChatApi.newId();
              },
            ),
          ],
        ],
        if (error != null) ErrorLine(error!),
        if (!pending) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy ? null : submit,
            child: busy
                ? const Busy()
                : Text(
                    match == null
                        ? '查找群聊'
                        : match.joined
                        ? '打开群聊'
                        : match.open
                        ? '直接加入'
                        : '申请加入',
                  ),
          ),
        ],
        PanelAnchor(
          builder: (source) => TextButton(
            onPressed: busy
                ? null
                : () => showJoinRequests(source, widget.chat),
            child: const Text('我的入群申请'),
          ),
        ),
      ],
    );
  }
}

class JoinPolicySetting extends StatelessWidget {
  const JoinPolicySetting(this.open, this.onChanged, {super.key});
  final bool open;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: MenuRow(
      '允许直接加入',
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!open),
      trailing: Switch(value: open, onChanged: onChanged),
      subtitle: Text(
        open ? '知道群 ID 的用户可直接加入' : '入群申请需群主或管理员审批',
        style: context.ui.caption,
      ),
    ),
  );
}
