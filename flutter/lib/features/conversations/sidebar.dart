import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/live_connection.dart' as live;
import '../../data/local_files.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../../ui/window_frame.dart';
import 'time_label.dart';
import 'invitations.dart';
import 'notification_settings.dart';
import 'appearance_page.dart';
import 'profile_dialog.dart';
import '../chat/chat_avatar.dart';
import 'cache_management.dart';

class Sidebar extends StatelessWidget {
  const Sidebar(
    this.chat, {
    super.key,
    required this.create,
    required this.logout,
    required this.collapse,
    required this.onOpen,
    required this.query,
    required this.filter,
    required this.onFilter,
    required this.onTheme,
  });
  final ChatController chat;
  final VoidCallback create, logout;
  final VoidCallback? collapse;
  final void Function(Timeline, Rect) onOpen;
  final TextEditingController query;
  final int filter;
  final ValueChanged<int> onFilter;
  final ValueChanged<ThemeMode> onTheme;
  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final framed = context.findAncestorWidgetOfExactType<WindowFrame>() != null;
    final state = chat.live.state;
    final online = state == live.ConnectionState.online;
    final label = chat.offline
        ? '离线'
        : chat.localOnly
        ? '连接中'
        : switch (state) {
            live.ConnectionState.online => '已连接',
            live.ConnectionState.retrying => '正在重连',
            live.ConnectionState.paused => '连接已暂停',
            _ => '连接中',
          };
    final all = chat.repo.rooms.values;
    final unread = all.where((t) => t.room.unread > 0).length;
    return ColoredBox(
      color: ui.panel,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
            child: Row(
              children: [
                if (collapse != null)
                  ToolButton(LucideIcons.panelLeft, '收起侧栏', collapse)
                else if (!framed)
                  const BrandMark(size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    framed ? '会话' : 'TR Chat',
                    style: ui.title.copyWith(fontSize: 19, letterSpacing: -.5),
                  ),
                ),
                Badge.count(
                  count: chat.inbox.length,
                  isLabelVisible: chat.inbox.isNotEmpty,
                  offset: const Offset(-1, 2),
                  child: ToolButton(
                    LucideIcons.inbox,
                    '邀请收件箱',
                    chat.localOnly ? null : () => showInbox(context, chat),
                  ),
                ),
                ToolButton(
                  LucideIcons.squarePen,
                  '新建会话',
                  chat.localOnly ? null : create,
                  size: 20,
                ),
              ],
            ),
          ),
          ValueListenableBuilder(
            valueListenable: query,
            builder: (context, value, child) => Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: TextField(
                controller: query,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: '搜索会话',
                  prefixIcon: const Icon(LucideIcons.search, size: 17),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 40,
                  ),
                  suffixIcon: value.text.isEmpty
                      ? null
                      : ToolButton(
                          LucideIcons.x,
                          '清空搜索',
                          query.clear,
                          size: 16,
                        ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Tabs(
              ['全部', unread == 0 ? '未读' : '未读 $unread', '群聊'],
              filter,
              onFilter,
            ),
          ),
          if (chat.error != null)
            ErrorLine(chat.error!, retry: () => chat.sync(full: true)),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: query,
              builder: (context, value, child) {
                final keyword = value.text.trim().toLowerCase();
                final items =
                    all
                        .where(
                          (t) =>
                              (filter == 0 ||
                                  (filter == 1 && t.room.unread > 0) ||
                                  (filter == 2 && t.room.group)) &&
                              t.room.title.toLowerCase().contains(keyword),
                        )
                        .toList()
                      ..sort((a, b) {
                        final order = b.room.activeAt.compareTo(
                          a.room.activeAt,
                        );
                        return order != 0
                            ? order
                            : int.parse(b.room.id)
                                  .compareTo(int.parse(a.room.id));
                      });
                if (!chat.repo.loaded &&
                    chat.syncing &&
                    all.isEmpty &&
                    !chat.offline) {
                  return const Busy();
                }
                if (items.isEmpty) {
                  return EmptyView(
                    keyword.isNotEmpty
                        ? '没有匹配的会话'
                        : filter == 1
                        ? '暂无未读消息'
                        : filter == 2
                        ? '暂无群聊'
                        : chat.localOnly
                        ? '本机暂无缓存会话'
                        : '还没有会话',
                    icon: keyword.isNotEmpty
                        ? LucideIcons.search
                        : LucideIcons.messagesSquare,
                    action: !chat.localOnly && filter != 1 && keyword.isEmpty
                        ? TextButton(
                            onPressed: create,
                            child: const Text('新建会话'),
                          )
                        : null,
                  );
                }
                return RefreshIndicator(
                  onRefresh: () => chat.sync(full: true),
                  child: ListView.builder(
                    key: PageStorageKey('rooms-$filter'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final t = items[i];
                      return ConversationTile(
                        chat,
                        t,
                        selected: chat.active == t,
                        wide: collapse != null,
                        onTap: (rect) {
                          FocusScope.of(context).unfocus();
                          onOpen(t, rect);
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
            child: PopupMenuButton<String>(
              tooltip: '账号与外观',
              position: PopupMenuPosition.over,
              onSelected: (value) {
                if (value == 'logout') {
                  logout();
                } else if (value == 'profile') {
                  showDialog(
                    context: context,
                    builder: (_) => ProfileDialog(chat),
                  );
                } else if (value == 'appearance') {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          AppearancePage(chat.appearance, dark: ui.dark),
                    ),
                  );
                } else if (value == 'notifications') {
                  showDialog(
                    context: context,
                    builder: (_) => NotificationSettings(chat.alerts),
                  );
                } else if (value == 'cache') {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => CacheManagement(
                        chat.repo.cache!,
                        accounts: chat.repo.accounts,
                      ),
                    ),
                  );
                } else if (value == 'connect') {
                  chat.start();
                } else {
                  onTheme(ThemeMode.values.byName(value));
                }
              },
              itemBuilder: (_) => [
                for (final (id, icon, text) in [
                  if (!chat.localOnly)
                    ('profile', LucideIcons.userRoundPen, '头像与昵称'),
                  ('notifications', LucideIcons.bell, '消息通知'),
                  ('appearance', LucideIcons.palette, '自定义外观'),
                  if (chat.repo.cache != null)
                    ('cache', LucideIcons.hardDrive, '缓存管理'),
                  ('system', LucideIcons.monitor, '跟随系统'),
                  ('light', LucideIcons.sun, '浅色外观'),
                  ('dark', LucideIcons.moon, '深色外观'),
                  if (!online) ('connect', LucideIcons.refreshCw, '重新连接'),
                  ('logout', LucideIcons.logOut, '退出登录'),
                ])
                  PopupMenuItem(
                    value: id,
                    child: Row(
                      children: [
                        Icon(icon, size: 17),
                        const SizedBox(width: 12),
                        Text(text),
                      ],
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    ChatAvatar(chat, chat.me.name, chat.me.avatarUrl),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            chat.me.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(
                                Icons.circle,
                                size: 8,
                                color: online ? ui.success : ui.muted,
                              ),
                              const SizedBox(width: 6),
                              Text(label, style: ui.caption),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(LucideIcons.chevronsUpDown, size: 16, color: ui.muted),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ConversationTile extends StatelessWidget {
  const ConversationTile(
    this.chat,
    this.timeline, {
    super.key,
    required this.selected,
    required this.onTap,
    required this.wide,
  });
  final Timeline timeline;
  final ChatController chat;
  final bool selected;
  final bool wide;
  final ValueChanged<Rect> onTap;

  String _pending(Outgoing message) {
    final file = message.file;
    if (file == null) return message.text;
    return switch (file.category) {
      FileCategory.image => '[图片]',
      FileCategory.video => '[视频]',
      _ => file.name,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final room = timeline.room;
    final preview = timeline.draft.isNotEmpty && (!selected || !wide)
        ? '[草稿] ${timeline.draft}'
        : timeline.pending.isNotEmpty
        ? '[待发送] ${_pending(timeline.pending.last)}'
        : room.last?.preview ?? '暂无消息';
    final card = Material(
      color: selected ? ui.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () {
          final box = context.findRenderObject()! as RenderBox;
          onTap(box.localToGlobal(Offset.zero) & box.size);
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 12, 12, 12),
          child: Row(
            children: [
              ChatAvatar.conversation(chat, room, size: 40),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            room.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(listLabel(room.activeAt), style: ui.caption),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview.replaceAll('\n', ' '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui.caption.copyWith(fontSize: 13),
                          ),
                        ),
                        if (room.unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            constraints: const BoxConstraints(
                              minWidth: 19,
                              minHeight: 19,
                            ),
                            decoration: BoxDecoration(
                              color: ui.ink,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              room.unread > 99 ? '99+' : '${room.unread}',
                              style: TextStyle(
                                color: ui.canvas,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Visibility.maintain(visible: wide || !selected, child: card),
    );
  }
}
