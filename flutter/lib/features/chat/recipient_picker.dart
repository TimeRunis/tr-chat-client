import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../domain/timeline.dart';
import '../../ui/spaced_sliver_list.dart';
import 'chat_avatar.dart';

class RecipientPicker extends StatefulWidget {
  const RecipientPicker(
    this.chat, {
    super.key,
    required this.title,
    required this.preview,
    required this.onSelected,
    this.extra,
  });
  final ChatController chat;
  final String title, preview;
  final ValueChanged<Timeline> onSelected;
  final Widget? extra;

  @override
  State<RecipientPicker> createState() => _RecipientPickerState();
}

class _RecipientPickerState extends State<RecipientPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    return TrPanelDialog(
      widget.title,
      TrColumn(
        padding: EdgeInsets.zero,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.preview,
            style: context.ui.caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索会话',
            ),
            onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
          ),
          if (widget.extra != null) widget.extra!,
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .4).clamp(
              168.0,
              360.0,
            ),
            child: ListenableBuilder(
              listenable: chat,
              builder: (context, _) {
                final rooms =
                    chat.repo.rooms.values
                        .where(
                          (t) =>
                              chat.canSend(t) &&
                              t.room.title.toLowerCase().contains(query),
                        )
                        .toList()
                      ..sort(
                        (a, b) => b.room.activeAt.compareTo(a.room.activeAt),
                      );
                if (rooms.isEmpty) {
                  if (chat.syncing) return const Center(child: TrBusy());
                  return Center(
                    child: Text(
                      chat.localOnly ? '连接服务器后可发送' : '没有可发送的会话',
                      style: context.ui.caption,
                    ),
                  );
                }
                return TrFastScrollView(
                  slivers: [
                    SpacedSliverList(
                      itemCount: rooms.length,
                      itemBuilder: (context, index) {
                        final t = rooms[index];
                        return RecipientTile(
                          chat,
                          t,
                          onTap: () => widget.onSelected(t),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class RecipientTile extends StatelessWidget {
  const RecipientTile(this.chat, this.t, {super.key, this.onTap});
  final ChatController chat;
  final Timeline t;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TrRow(
    leading: ChatAvatar.conversation(chat, t.room),
    title: Text(t.room.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      '${t.room.group ? "群聊" : "私聊"} · ${t.room.group ? t.room.id : t.room.peer?.id ?? t.room.id}',
    ),
    onTap: onTap,
  );
}
