import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../chat/chat_avatar.dart';
import 'invitations.dart';

class StartDirect extends StatefulWidget {
  const StartDirect(this.chat, {super.key});
  final ChatController chat;

  @override
  State<StartDirect> createState() => _StartDirectState();
}

class _StartDirectState extends State<StartDirect> {
  String query = '', requestId = ChatApi.newId();
  Person? result;
  String? error;
  bool busy = false;

  Future<void> lookup() async {
    if (busy || result != null) return;
    final id = query.trim();
    setState(() {
      error = null;
      busy = true;
    });
    try {
      if (id.isEmpty) throw const ChatError('请填写对方的用户 ID');
      final person = await widget.chat.lookup(id);
      if (!mounted || query.trim() != id) return;
      if (person.id != id) throw const ChatError('用户 ID 不匹配，请重新查找');
      result = person;
    } on ChatError catch (e) {
      if (query.trim() == id) error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(Person person) async {
    if (busy || result != person || query.trim() != person.id) return;
    final chat = widget.chat;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final direct = _existing(person);
      if (direct != null) {
        chat.select(direct.id);
      } else {
        if (chat.sentInvitations.containsValue(person.id)) return;
        final invitation = await chat.create(
          requestId: requestId,
          peer: person.id,
        );
        if (!mounted) return;
        if (invitation != null) {
          chat.inform(applicationStatus(invitation, chat.me.id));
        }
      }
      if (mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      error = e.message;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Conversation? _existing(Person person) => widget.chat.repo.rooms.values
      .map((t) => t.room)
      .where((r) => !r.group && !r.readOnly && r.peer?.id == person.id)
      .firstOrNull;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final person = result;
      final joined = person != null && _existing(person) != null;
      final pending =
          !joined &&
          person != null &&
          widget.chat.sentInvitations.containsValue(person.id);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            autofocus: true,
            enabled: !busy,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.search,
            onChanged: (value) => setState(() {
              query = value;
              result = null;
              error = null;
              requestId = ChatApi.newId();
            }),
            onSubmitted: (_) => lookup(),
            decoration: const InputDecoration(
              hintText: '对方的用户 ID',
              prefixIcon: Icon(LucideIcons.search, size: 18),
            ),
          ),
          if (person != null) ...[
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: ChatAvatar(
                widget.chat,
                person.name,
                person.avatarUrl,
                size: 44,
              ),
              title: Text(
                person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('用户 ID  ${person.id}', style: context.ui.caption),
            ),
          ],
          if (error != null) ErrorLine(error!),
          const SizedBox(height: 16),
          if (pending)
            Text('已提交私聊申请，等待对方确认', style: context.ui.caption)
          else
            FilledButton(
              onPressed: busy
                  ? null
                  : person == null
                  ? lookup
                  : () => confirm(person),
              child: busy
                  ? const Busy()
                  : Text(
                      person == null
                          ? '查找用户'
                          : joined
                          ? '打开私聊'
                          : '发起私聊',
                    ),
            ),
        ],
      );
    },
  );
}
