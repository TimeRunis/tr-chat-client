import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/windows_file_drop.dart';
import '../../data/chat_api.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../chat/media_picker.dart';
import '../chat/chat_avatar.dart';

class ProfileDialog extends StatefulWidget {
  const ProfileDialog(this.chat, {super.key});
  final ChatController chat;
  @override
  State<ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<ProfileDialog> {
  ChatController get chat => widget.chat;
  late String name = chat.me.name;
  Uint8List? selected;
  bool busy = false, remove = false;
  String? error;
  Future<void> pick({List<String>? dropped}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final image = await pickAvatar(context, dropped: dropped);
      if (image == null) return;
      selected = image;
      remove = false;
    } catch (e) {
      error = e is ChatError ? e.message : '无法读取所选图片，请重新选择';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy) return;
    if (remove && !await confirm(context, '删除当前头像？', '保存后将恢复默认头像。', '删除头像')) {
      return;
    }
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (name.trim() != chat.me.name) await chat.updateProfile(name);
      if (!mounted || chat.closed) return;
      if (selected != null || remove) await chat.changeAvatar(selected);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      error = e is ChatError ? e.message : '无法保存个人资料，请稍后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PanelDialog(
    '头像与昵称',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: AvatarDropTarget(
            onDrop: busy ? null : (paths) => pick(dropped: paths),
            child: InkWell(
              onTap: busy ? null : pick,
              customBorder: const CircleBorder(),
              child: Stack(
                children: [
                  if (selected != null || remove)
                    Avatar(
                      name,
                      size: 96,
                      image: selected == null ? null : MemoryImage(selected!),
                    )
                  else
                    ChatAvatar(chat, chat.me.name, chat.me.avatarUrl, size: 96),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: context.ui.ink,
                      child: Icon(
                        LucideIcons.camera,
                        size: 16,
                        color: context.ui.canvas,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: busy ? null : pick,
              child: Text(
                chat.me.avatarUrl == null && selected == null ? '选择头像' : '更换头像',
              ),
            ),
            if (selected != null || remove)
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        selected = null;
                        remove = false;
                        error = null;
                      }),
                child: const Text('撤销更改'),
              )
            else if (chat.me.avatarUrl != null)
              TextButton(
                onPressed: busy ? null : () => setState(() => remove = true),
                child: Text('删除头像', style: TextStyle(color: context.ui.danger)),
              ),
          ],
        ),
        if (selected != null)
          Text(
            '保存后使用裁切后的头像',
            textAlign: TextAlign.center,
            style: context.ui.caption,
          ),
        const SizedBox(height: 16),
        TextFormField(
          initialValue: name,
          enabled: !busy,
          onChanged: (value) => name = value,
          onFieldSubmitted: (_) => save(),
          decoration: const InputDecoration(labelText: '昵称'),
        ),
        if (error != null) ErrorLine(error!),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy ? null : save,
          child: busy ? const Busy() : const Text('保存'),
        ),
      ],
    ),
  );
}
