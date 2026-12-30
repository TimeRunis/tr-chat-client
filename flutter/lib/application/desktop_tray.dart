import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../features/conversations/time_label.dart';
import '../ui/conversation_card.dart';
import '../ui/tray_menu.dart';
import '../domain/alerts.dart';
import '../domain/models.dart';
import 'chat_controller.dart';

class TrayUnread {
  final _ignored = <String, int>{};
  List<Conversation> rows = [];
  Conversation? get flashing =>
      rows.where((r) => r.latest > (_ignored[r.membership] ?? 0)).firstOrNull;

  void update(Iterable<Conversation> rooms) {
    rows = rooms.where((r) => r.unread > 0 && !r.readOnly).toList()
      ..sort((a, b) => b.activeAt.compareTo(a.activeAt));
    final memberships = rows.map((r) => r.membership).toSet();
    _ignored.removeWhere((id, _) => !memberships.contains(id));
  }

  void ignore() {
    for (final r in rows) {
      _ignored[r.membership] = r.latest;
    }
  }
}

/// Runs from controller notifications even while the hidden window has no frames.
class DesktopTray {
  DesktopTray(this.chat, this.channel) {
    chat.addListener(sync);
  }
  final ChatController chat;
  final MethodChannel channel;
  final unread = TrayUnread();
  List<int> colors = [];
  String signature = '';
  String? avatarKey;
  bool disposed = false;
  late ThemeData theme;
  late ui.FlutterView view;
  int _renderId = 0;

  void updateTheme(BuildContext context) {
    view = View.of(context);
    theme = Theme.of(context);
    final ui = context.ui;
    colors = [
      ui.panel,
      ui.ink,
      ui.muted,
      ui.selected,
      context.accent,
      ui.line,
      ui.danger,
    ].map((c) => c.toARGB32() & 0xffffff).toList();
    sync();
  }

  void ignore() {
    unread.ignore();
    sync();
  }

  void open(String membership) {
    final room = unread.rows
        .where((r) => r.membership == membership)
        .firstOrNull;
    if (room != null) {
      chat.alerts.open(MessageAlert.route(chat.alerts.account, room));
    }
  }

  String get _tooltip {
    final user = chat.me;
    final heading = 'TR Chat · ID ${user.id}\n';
    final name = user.name
        .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), ' ')
        .trim();
    // NOTIFYICONDATAW reserves one of its 128 UTF-16 units for the terminator.
    if (heading.length + name.length <= 127) return '$heading$name';
    final text = StringBuffer(heading);
    for (final character in name.characters) {
      if (text.length + character.length > 126) break;
      text.write(character);
    }
    return '$text…';
  }

  void sync() {
    if (disposed || chat.closed || colors.isEmpty) return;
    unread.update(chat.repo.rooms.values.map((t) => t.room));
    final current = unread.flashing;
    final rows = [
      for (final r in unread.rows)
        [
          r.membership,
          r.title,
          r.unread,
          _url(r),
          r.activeAt.millisecondsSinceEpoch,
          _preview(r),
          _online(r),
        ],
    ];
    final tooltip = _tooltip;
    final key = jsonEncode([colors, rows, current != null, tooltip]);
    if (key != signature) {
      signature = key;
      _renderId++;
      unawaited(
        channel.invokeMethod<void>('trayUpdate', [
          colors,
          [for (final r in unread.rows) r.membership],
          current != null,
          tooltip,
        ]),
      );
    }
    final next = current == null
        ? null
        : jsonEncode([
            current.membership,
            _url(current),
            current.title,
            colors,
          ]);
    if (next == avatarKey) return;
    avatarKey = next;
    if (next != null && current != null) unawaited(_icon(next, current));
  }

  String? _url(Conversation room) =>
      room.group ? room.avatarUrl : room.peer?.avatarUrl;
  bool? _online(Conversation room) =>
      room.group || room.peer == null ? null : chat.isOnline(room.peer!.id);
  String? _mention(Conversation room) => chat.alerts.settings.preview
      ? chat.repo.rooms[room.id]?.mentions.after(room.read)?.text
      : null;
  String? _reply(Conversation room) => chat.alerts.settings.preview
      ? chat.repo.rooms[room.id]?.replies.after(room.read)?.preview
      : null;
  String _preview(Conversation room) {
    if (!chat.alerts.settings.preview) return '新消息';
    final mention = _mention(room);
    final reply = _reply(room);
    final text = mention != null
        ? '[有人@我] $mention'
        : reply != null
        ? '[有人回复我] $reply'
        : room.last?.preview ?? '新消息';
    return text.characters.take(72).toString().replaceAll(RegExp(r'\s+'), ' ');
  }

  Future<ui.Image?> _photo(Conversation room, int width) async {
    final url = _url(room);
    if (url == null) return null;
    try {
      final data = await chat.avatar(url).timeout(const Duration(seconds: 3));
      if (disposed) return null;
      final codec = await ui.instantiateImageCodec(
        data,
        targetWidth: width,
        allowUpscaling: false,
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Widget _avatar(Conversation room, ui.Image? image, double size) {
    final avatar = TrAvatar(
      room.title,
      size: size,
      icon: room.group ? LucideIcons.usersRound : null,
      photo: image == null
          ? null
          : RawImage(
              image: image,
              width: size,
              height: size,
              fit: BoxFit.cover,
            ),
    );
    final online = _online(room);
    if (size == 32 || online == null) return avatar;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(right: -1, bottom: -1, child: TrPresenceDot(online)),
      ],
    );
  }

  Future<void> _icon(String key, Conversation room) async {
    final image = await _photo(room, 64);
    try {
      if (disposed || key != avatarKey) return;
      final pixels = await trayPixels(
        view: view,
        theme: theme,
        size: const Size.square(32),
        scale: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.canvasColor,
            borderRadius: BorderRadius.circular(room.group ? 11 : 16),
          ),
          child: _avatar(room, image, 32),
        ),
      );
      if (!disposed && key == avatarKey) {
        await channel.invokeMethod<void>('trayAvatar', pixels);
      }
    } finally {
      image?.dispose();
    }
  }

  // Only rasterize the visible rows when Windows opens or scrolls the menu.
  // Ignore late avatar results from a previous scroll, account or theme.
  Future<void> render(List<Object?> request) async {
    if (disposed || colors.isEmpty) return;
    final id = ++_renderId;
    final first = request[1] as int, count = request[2] as int;
    final scale = (request[3] as int) / 96;
    final rooms = unread.rows.skip(first).take(count).toList();
    final photos = List<ui.Image?>.filled(rooms.length, null);
    Future<void> paint() async {
      if (disposed || id != _renderId) return;
      final pixels = await trayPixels(
        view: view,
        theme: theme,
        size: TrayMenu.size(count),
        scale: scale,
        child: TrayMenu(
          count: unread.rows.length,
          flashing: unread.flashing != null,
          cards: [
            for (final (i, room) in rooms.indexed)
              ConversationCard(
                avatar: _avatar(room, photos[i], 40),
                title: room.title,
                time: listLabel(room.activeAt),
                preview: _preview(room),
                unread: room.unread,
                mentioned: _mention(room) != null || _reply(room) != null,
              ),
          ],
        ),
      );
      if (!disposed && id == _renderId) {
        await channel.invokeMethod<void>('trayPixels', [request.first, pixels]);
      }
    }

    await paint();
    if (disposed || id != _renderId || !rooms.any((r) => _url(r) != null)) {
      return;
    }
    try {
      await Future.wait([
        for (final (i, room) in rooms.indexed)
          _photo(room, (40 * scale).ceil()).then((image) => photos[i] = image),
      ]);
      if (photos.any((image) => image != null)) await paint();
    } finally {
      for (final image in photos) {
        image?.dispose();
      }
    }
  }

  void dispose() {
    disposed = true;
    chat.removeListener(sync);
    unawaited(
      channel.invokeMethod<void>('trayUpdate', [colors, [], false, 'TR Chat']),
    );
  }
}
