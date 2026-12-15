import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/windows_file_drop.dart';
import '../../data/chat_api.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../chat/chat_avatar.dart';
import '../chat/media_picker.dart';

class GroupAvatar extends StatefulWidget {
  const GroupAvatar(this.chat, this.timeline, {super.key});
  final ChatController chat;
  final Timeline timeline;

  @override
  State<GroupAvatar> createState() => _GroupAvatarState();
}

class _GroupAvatarState extends State<GroupAvatar> {
  ChatController get chat => widget.chat;
  Timeline get timeline => widget.timeline;
  bool get canEdit =>
      !chat.localOnly && chat.repo.owns(timeline) && timeline.room.canManage;
  bool busy = false;
  String? error;

  void view(BuildContext source) {
    showPanel<void>(
      context: source,
      builder: (_) => ListenableBuilder(
        listenable: chat,
        builder: (context, _) {
          if (!chat.repo.owns(timeline)) {
            return const PanelDialog('群聊已不可用', Text('你已不在这个群聊中。'));
          }
          return PanelDialog(
            '群头像',
            LayoutBuilder(
              builder: (_, box) => Center(
                child: ChatAvatar.conversation(
                  chat,
                  timeline.room,
                  size: box.maxWidth.clamp(0.0, 320.0),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> edit({bool remove = false, List<String>? dropped}) async {
    if (busy || !canEdit) return;
    final room = timeline.room;
    try {
      Uint8List? bytes;
      if (error != null) setState(() => error = null);
      if (remove) {
        if (!await confirm(
          context,
          '删除群头像？',
          '「${room.title}」将恢复默认群图标，所有成员都能看到此更改。',
          '删除头像',
        )) {
          return;
        }
      } else {
        setState(() => busy = true);
        final selected = await pickAvatar(
          context,
          group: true,
          dropped: dropped,
        );
        if (selected == null || !mounted || !canEdit) return;
        setState(() => busy = false);
        final ok = await showPanel<bool>(
          context: context,
          builder: (ctx) => PanelDialog(
            '预览群头像',
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Avatar(
                    room.title,
                    size: 152,
                    icon: LucideIcons.usersRound,
                    image: MemoryImage(selected),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '保存后，「${room.title}」的所有成员都能看到新头像。',
                  textAlign: TextAlign.center,
                  style: ctx.ui.caption,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('保存群头像'),
                ),
              ],
            ),
          ),
        );
        if (ok != true) return;
        bytes = selected;
      }
      if (!mounted || !canEdit) return;
      if (timeline.room.avatarUrl != room.avatarUrl) {
        throw const ChatError('群头像已由其他成员更新，请确认后重试', 409);
      }
      setState(() => busy = true);
      await chat.changeGroupAvatar(timeline, bytes);
    } catch (e) {
      error = e is ChatError ? e.message : '无法更新群头像，请稍后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = timeline.room;
    final hasPhoto = room.avatarUrl != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AvatarDropTarget(
              onDrop: canEdit && !busy ? (paths) => edit(dropped: paths) : null,
              child: Semantics(
                label: '群头像',
                button: hasPhoto || canEdit,
                child: PanelAnchor(
                  builder: (source) => InkWell(
                    onTap: hasPhoto
                        ? () => view(source)
                        : canEdit && !busy
                        ? edit
                        : null,
                    borderRadius: BorderRadius.circular(22),
                    child: ChatAvatar.conversation(chat, room, size: 64),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.title,
                    style: context.ui.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (canEdit)
                    Wrap(
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            alignment: Alignment.centerLeft,
                          ),
                          onPressed: busy ? null : edit,
                          child: Text(hasPhoto ? '更换群头像' : '设置群头像'),
                        ),
                        if (hasPhoto)
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: context.ui.danger,
                            ),
                            onPressed: busy ? null : () => edit(remove: true),
                            child: const Text('删除群头像'),
                          ),
                      ],
                    )
                  else
                    Text('群聊', style: context.ui.caption),
                ],
              ),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null) ErrorLine(error!),
        const SizedBox(height: 16),
      ],
    );
  }
}
