import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../data/live_connection.dart' as live;
import '../../data/local_files.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/conversation_card.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';
import '../../ui/menu_row.dart';
import '../../ui/floating_filters.dart';
import 'performance_page.dart';
import 'general_page.dart';
import 'about_page.dart';
import 'time_label.dart';
import 'invitations.dart';
import 'notification_settings.dart';
import 'appearance_page.dart';
import 'account_info_dialog.dart';
import '../chat/chat_avatar.dart';
import 'cache_management.dart';
import 'downloads_page.dart';

class Sidebar extends StatelessWidget {
  const Sidebar(
    this.chat, {
    super.key,
    required this.create,
    required this.openAccount,
    required this.openDownloads,
    required this.collapse,
    required this.onOpen,
    required this.query,
    required this.filter,
    required this.onFilter,
  });
  final ChatController chat;
  final ValueChanged<BuildContext> create;
  final VoidCallback openAccount;
  final Future<void> Function(BuildContext) openDownloads;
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
                  count: chat.inboxCount,
                  isLabelVisible: chat.inboxCount > 0,
                  offset: const Offset(-1, 2),
                  child: PanelAnchor(
                    builder: (source) => ToolButton(
                      LucideIcons.inbox,
                      '收件箱',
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
                  suffixIconConstraints: const BoxConstraints(maxHeight: 40),
                  suffixIcon: switch (chat.repo.cache) {
                    _ when value.text.isNotEmpty => ToolButton(
                      LucideIcons.x,
                      '清空搜索',
                      query.clear,
                      size: 16,
                    ),
                    final cache? => DownloadShortcut(
                      cache.downloads,
                      chat.offlineDownloads,
                      openDownloads,
                    ),
                    null => null,
                  },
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
    Future<void> Function(BuildContext) openDownloads,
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
              AccountDrawer(chat, logout: logout, openDownloads: openDownloads),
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
    required this.openDownloads,
  });
  final ChatController chat;
  final VoidCallback logout;
  final Future<void> Function(BuildContext) openDownloads;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final online = chat.live.state == live.ConnectionState.online;
    Future<void> select(String value, BuildContext source) async {
      if (value == 'downloads') {
        await openDownloads(source);
        if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        }
        return;
      }
      if (value == 'account' || value == 'notifications') {
        await showPanel<void>(
          context: source,
          builder: (_) => value == 'account'
              ? AccountInfoDialog(chat)
              : NotificationSettings(chat.alerts),
        );
        if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        }
        return;
      }
      Navigator.pop(context);
      if (value == 'about') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => AboutPage(chat.updates, proxy: chat.repo.api.proxy),
          ),
        );
      } else if (value == 'logout') {
        logout();
      } else if (value == 'appearance') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => AppearancePage(chat.appearance),
          ),
        );
      } else if (value == 'general') {
        Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const GeneralPage()),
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
                ('account', LucideIcons.userRoundPen, '账号信息'),
              ('notifications', LucideIcons.bell, '消息通知'),
              if (Theme.of(context).platform == TargetPlatform.windows)
                ('general', LucideIcons.settings, '通用设置'),
              ('appearance', LucideIcons.palette, '外观设置'),
              ('performance', LucideIcons.gauge, '性能设置'),
              if (chat.repo.cache != null) ...[
                ('downloads', LucideIcons.download, '下载'),
                ('cache', LucideIcons.hardDrive, '缓存管理'),
              ],
              ('about', LucideIcons.info, '关于'),
              if (!online) ('connect', LucideIcons.refreshCw, '重新连接'),
              ('logout', LucideIcons.logOut, '退出登录'),
            ]) ...[
              if (id == 'logout') const Divider(height: 20),
              PanelAnchor(
                builder: (source) => MenuRow(
                  text,
                  destructive: id == 'logout',
                  leading: Icon(icon, size: 18),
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
    if (file == null) {
      return message.forward?.file.preview ?? message.pendingText;
    }
    return switch (file.category) {
      FileCategory.image => '[图片]',
      FileCategory.video => '[视频]',
      _ => file.name,
    };
  }

  @override
  Widget build(BuildContext context) {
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
        child: ConversationCard(
          avatar: ChatAvatar.conversation(chat, room, size: 40),
          title: room.title,
          time: listLabel(room.activeAt),
          preview: preview,
          unread: room.unread,
          mentioned: mention != null,
          selected: selected,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Visibility.maintain(visible: wide || !selected, child: card),
    );
  }
}
