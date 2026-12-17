import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../chat/chat_avatar.dart';

class InviteFriend extends StatelessWidget {
  const InviteFriend(this.chat, this.exclude, this.select, {super.key});
  final ChatController chat;
  final Iterable<Person> exclude;
  final ValueChanged<Person>? select;

  Future<void> _choose(BuildContext context) async {
    final excluded = {chat.me.id, ...exclude.map((p) => p.id)};
    final friends = [
      for (final t in chat.repo.rooms.values)
        if (!t.room.group &&
            !t.room.readOnly &&
            t.room.peer != null &&
            !excluded.contains(t.room.peer!.id))
          t.room.peer!,
    ]..sort((a, b) => a.name.compareTo(b.name));
    var query = '';
    final choice = await showPanel<Person>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final matches = friends
              .where(
                (p) =>
                    p.name.toLowerCase().contains(query) ||
                    p.id.contains(query),
              )
              .toList();
          return PanelDialog(
            '选择好友',
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (friends.isNotEmpty)
                  TextField(
                    decoration: const InputDecoration(hintText: '搜索昵称或用户 ID'),
                    onChanged: (v) =>
                        update(() => query = v.trim().toLowerCase()),
                  ),
                if (matches.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      friends.isEmpty ? '暂无可邀请的好友' : '未找到好友',
                      style: context.ui.caption,
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .45,
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: matches.length,
                      itemBuilder: (_, i) {
                        final p = matches[i];
                        return ListTile(
                          leading: ChatAvatar(
                            chat,
                            p.name,
                            p.avatarUrl,
                            userId: p.id,
                            size: 36,
                          ),
                          title: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('用户 ID  ${p.id}'),
                          onTap: () => Navigator.pop(context, p),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (choice != null && context.mounted) select?.call(choice);
  }

  @override
  Widget build(BuildContext context) => PanelAnchor(
    builder: (source) => TextButton(
      onPressed: select == null ? null : () => _choose(source),
      child: const Text('从好友中选择'),
    ),
  );
}
