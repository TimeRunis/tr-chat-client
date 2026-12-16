import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/live_connection.dart' as live;
import '../../data/local_files.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';
import '../../ui/floating_filters.dart';
import 'performance_page.dart';
import '../update_dialog.dart';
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
    required this.openAccount,
    required this.collapse,
    required this.onOpen,
    required this.query,
    required this.filter,
    required this.onFilter,
  });
  final ChatController chat;
  final ValueChanged<BuildContext> create;
  final VoidCallback openAccount;
  final VoidCallback? collapse;
  final void Function(Timeline, Rect) onOpen;
  final TextEditingController query;
  final int filter;
  final ValueChanged<int> onFilter;
  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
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
                Expanded(
                  child: Tooltip(
                    message: '账号与外观',
                    child: InkWell(
                      onTap: openAccount,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            ChatAvatar(chat, chat.me.name, chat.me.avatarUrl),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    chat.me.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ui.title.copyWith(fontSize: 15),
                                  ),
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.circle,
                                        size: 7,
                                        color: online ? ui.success : ui.muted,
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: ui.caption,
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
                  ),
                ),
                if (collapse != null)
                  ToolButton(LucideIcons.panelLeft, '收起侧栏', collapse, size: 17),
                Badge.count(
                  count: chat.inbox.length,
                  isLabelVisible: chat.inbox.isNotEmpty,
                  offset: const Offset(-1, 2),
                  child: PanelAnchor(
                    builder: (source) => ToolButton(
                      LucideIcons.inbox,
                      '邀请收件箱',
                      chat.localOnly ? null : () => showInbox(source, chat),
                    ),
                  ),
                ),
                PanelAnchor(
                  builder: (source) => ToolButton(
                    LucideIcons.squarePen,
                    '新建会话',
                    chat.localOnly ? null : () => create(source),
                    size: 20,
                  ),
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
          if (chat.error != null)
            ErrorLine(chat.error!, retry: () => chat.sync(full: true)),
          Expanded(
            child: ListenableBuilder(
              listenable: chat.performance,
              builder: (_, _) => FloatingFilters(
                [
                  const FilterTab('全部', Icons.forum_rounded),
                  FilterTab(
                    '未读',
                    Icons.mark_chat_unread_rounded,
                    badge: unread,
                  ),
                  const FilterTab('群聊', Icons.groups_rounded),
                  const FilterTab('私聊', Icons.person_rounded),
                ],
                filter,
                onFilter,
                glass: chat.performance.glass,
                pageBuilder: (_, filter) => ValueListenableBuilder(
                  valueListenable: query,
                  builder: (context, value, child) {
                    final keyword = value.text.trim().toLowerCase();
                    final items =
                        all
                            .where(
                              (t) =>
                                  (filter == 0 ||
                                      (filter == 1 && t.room.unread > 0) ||
                                      (filter == 2 && t.room.group) ||
                                      (filter == 3 && !t.room.group)) &&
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
                            : filter == 3
                            ? '暂无私聊'
                            : '还没有会话',
                        icon: keyword.isNotEmpty
                            ? LucideIcons.search
                            : LucideIcons.messagesSquare,
                        action:
                            !chat.localOnly && filter != 1 && keyword.isEmpty
                            ? PanelAnchor(
                                builder: (source) => TextButton(
                                  onPressed: () => create(source),
                                  child: const Text('新建会话'),
                                ),
                              )
                            : null,
                      );
                    }
                    return RefreshIndicator(
                      onRefresh: () => chat.sync(full: true),
                      child: ListView.builder(
                        key: PageStorageKey('rooms-$filter'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 104),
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
            ),
          ),
        ],
      ),
    );
  }
}

class AccountDrawer extends StatelessWidget {
  static void show(
    BuildContext context,
    ChatController chat,
    VoidCallback logout,
    ValueChanged<ThemeMode> onTheme,
  ) {
    final duration = context.motion;
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierLabel: '收起账号菜单',
        barrierColor: Colors.black38,
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        pageBuilder: (_, _, _) => ListenableBuilder(
          listenable: chat,
          builder: (_, _) =>
              AccountDrawer(chat, logout: logout, onTheme: onTheme),
        ),
        transitionsBuilder: (_, animation, _, child) => Align(
          alignment: Alignment.centerLeft,
          child: MotionBuilder(
            animation: animation,
            child: child,
            builder: (t, child) => FractionalTranslation(
              translation: Offset(t - 1, 0),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  const AccountDrawer(
    this.chat, {
    super.key,
    required this.logout,
    required this.onTheme,
  });
  final ChatController chat;
  final VoidCallback logout;
  final ValueChanged<ThemeMode> onTheme;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final online = chat.live.state == live.ConnectionState.online;
    Future<void> select(String value, BuildContext source) async {
      if (value == 'profile' || value == 'notifications') {
        await showPanel<void>(
          context: source,
          builder: (_) => value == 'profile'
              ? ProfileDialog(chat)
              : NotificationSettings(chat.alerts),
        );
        if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        }
        return;
      }
      Navigator.pop(context);
      if (value == 'updates') {
        UpdateDialog.show(context, chat.repo.api.proxy);
      } else if (value == 'logout') {
        logout();
      } else if (value == 'custom') {
        try {
          await chat.appearance.save(chat.appearance.colors, custom: true);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('无法保存外观，请重试')));
          }
        }
      } else if (value == 'appearance') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => AppearancePage(chat.appearance, dark: ui.dark),
          ),
        );
      } else if (value == 'performance') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PerformancePage(chat.performance),
          ),
        );
      } else if (value == 'cache') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) =>
                CacheManagement(chat.repo.cache!, accounts: chat.repo.accounts),
          ),
        );
      } else if (value == 'connect') {
        chat.start();
      } else {
        onTheme(ThemeMode.values.byName(value));
      }
    }

    return Drawer(
      width: 310,
      backgroundColor: ui.canvas,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 0, 18),
              child: Row(
                children: [
                  ChatAvatar(chat, chat.me.name, chat.me.avatarUrl, size: 46),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          chat.me.name,
                          style: ui.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text('ID ${chat.me.id}', style: ui.caption),
                      ],
                    ),
                  ),
                  ToolButton(
                    LucideIcons.panelLeftClose,
                    '收起账号菜单',
                    () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 16),
            for (final (id, icon, text) in [
              if (!chat.localOnly)
                ('profile', LucideIcons.userRoundPen, '头像与昵称'),
              ('notifications', LucideIcons.bell, '消息通知'),
              ('appearance', LucideIcons.palette, '自定义外观'),
              ('performance', LucideIcons.gauge, '性能设置'),
              if (chat.repo.cache != null)
                ('cache', LucideIcons.hardDrive, '缓存管理'),
              ('updates', LucideIcons.download, '检查更新'),
              ('system', LucideIcons.monitor, '跟随系统'),
              ('light', LucideIcons.sun, '浅色外观'),
              ('dark', LucideIcons.moon, '深色外观'),
              ('custom', LucideIcons.swatchBook, '自定义预设'),
              if (!online) ('connect', LucideIcons.refreshCw, '重新连接'),
              ('logout', LucideIcons.logOut, '退出登录'),
            ]) ...[
              if (id == 'system' || id == 'logout') const Divider(height: 20),
              PanelAnchor(
                builder: (source) => ListTile(
                  dense: true,
                  minTileHeight: 48,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textColor: id == 'logout' ? ui.danger : ui.ink,
                  leading: Icon(
                    icon,
                    size: 18,
                    color: id == 'logout'
                        ? ui.danger
                        : context.accent == ui.ink
                        ? ui.muted
                        : context.accent,
                  ),
                  title: Text(text, style: const TextStyle(fontSize: 14)),
                  trailing:
                      (chat.appearance.custom
                              ? 'custom'
                              : chat.appearance.mode.name) ==
                          id
                      ? Icon(LucideIcons.check, size: 16, color: context.accent)
                      : null,
                  onTap: () => select(id, source),
                ),
              ),
            ],
          ],
        ),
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
    final mention = timeline.mentions.after(room.read);
    final preview = room.readOnly
        ? '只读 · 仅保留本机记录'
        : mention != null
        ? '[有人@我] ${mention.text}'
        : timeline.draft.isNotEmpty && (!selected || !wide)
        ? '[草稿] ${timeline.draft}'
        : timeline.pending.isNotEmpty
        ? '[待发送] ${_pending(timeline.pending.last)}'
        : room.last?.preview ?? '暂无消息';
    final card = Material(
      color: selected ? context.selectionTint : Colors.transparent,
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
                            style: TextStyle(
                              color: selected ? context.accent : ui.ink,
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
                            style: ui.caption.copyWith(
                              fontSize: 13,
                              color: mention == null ? null : context.highlight,
                              fontWeight: mention == null
                                  ? null
                                  : FontWeight.w600,
                            ),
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
                              color: context.accent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              room.unread > 99 ? '99+' : '${room.unread}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onPrimary,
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
