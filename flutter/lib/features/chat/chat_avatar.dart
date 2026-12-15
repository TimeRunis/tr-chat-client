import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../domain/models.dart';
import '../../ui/controls.dart';

/// Resolve an authenticated, versioned photo without giving UI widgets a token.
class ChatAvatar extends StatefulWidget {
  const ChatAvatar(
    this.chat,
    this.name,
    this.url, {
    super.key,
    this.size = 36,
    this.userId,
  }) : group = false;
  ChatAvatar.conversation(
    this.chat,
    Conversation room, {
    super.key,
    this.size = 36,
  }) : name = room.title,
       group = room.group,
       userId = room.group || room.readOnly ? null : room.peer?.id,
       url = room.group ? room.avatarUrl : room.peer?.avatarUrl;
  final bool group;
  final ChatController chat;
  final String name;
  final String? url;
  final String? userId;
  final double size;
  @override
  State<ChatAvatar> createState() => _ChatAvatarState();
}

class _ChatAvatarState extends State<ChatAvatar> {
  Future<Uint8List>? photo;
  bool local = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    local = widget.chat.localOnly;
    photo = widget.url == null ? null : widget.chat.avatar(widget.url!);
  }

  @override
  void didUpdateWidget(ChatAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.chat != widget.chat ||
        (local && !widget.chat.localOnly)) {
      load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.userId;
    final child = _photo();
    if (id == null) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          right: -1,
          bottom: -1,
          child: ListenableBuilder(
            listenable: widget.chat,
            builder: (_, _) => PresenceDot(widget.chat.isOnline(id)),
          ),
        ),
      ],
    );
  }

  Widget _photo() {
    final icon = widget.group ? LucideIcons.usersRound : null;
    if (photo == null) {
      return Avatar(widget.name, size: widget.size, icon: icon);
    }
    return FutureBuilder<Uint8List>(
      key: ValueKey(widget.url),
      future: photo,
      builder: (_, result) => Avatar(
        widget.name,
        icon: icon,
        size: widget.size,
        image: result.hasData
            ? ResizeImage(
                MemoryImage(result.data!),
                width: (widget.size * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                allowUpscaling: false,
              )
            : null,
      ),
    );
  }
}
