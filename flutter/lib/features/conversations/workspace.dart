import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../ui/chat_colors.dart';
import '../../ui/motion.dart';
import '../../domain/alerts.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../../ui/conversation_transition.dart';
import '../chat/chat_view.dart';
import 'new_conversation.dart';
import 'sidebar.dart';

/// Wrap the navigator so pushed settings pages and dialogs inherit the account's colors.
class AccountTheme extends StatelessWidget {
  const AccountTheme(this.chat, {super.key, required this.child});
  final ChatController chat;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([chat.appearance, chat.performance]),
    child: child,
    builder: (context, content) {
      final colors = chat.appearance.colors;
      final preset = chat.appearance.custom
          ? 'custom'
          : switch (chat.appearance.mode) {
              ThemeMode.system => MediaQuery.platformBrightnessOf(context).name,
              final mode => mode.name,
            };
      final media = MediaQuery.of(context);
      final disabled = media.disableAnimations || !chat.performance.animations;
      final duration = disabled
          ? Duration.zero
          : Duration(milliseconds: chat.performance.durationMs);
      final pages = AppPageTransitions(duration);
      return ChatColors(
        values: colors,
        preset: preset,
        child: MediaQuery(
          data: media.copyWith(disableAnimations: disabled),
          child: MotionScope(
            duration: duration,
            child: Theme(
              data: chatTheme(preset, colors).copyWith(
                pageTransitionsTheme: PageTransitionsTheme(
                  builders: {
                    for (final platform in TargetPlatform.values)
                      platform: pages,
                  },
                ),
              ),
              child: content!,
            ),
          ),
        ),
      );
    },
  );
}

class Workspace extends StatefulWidget {
  const Workspace(
    this.chat, {
    super.key,
    required this.logout,
    required this.onTheme,
  });
  final ChatController chat;
  final VoidCallback logout;
  final ValueChanged<ThemeMode> onTheme;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  final phone = GlobalKey<NavigatorState>();
  final panes = GlobalKey();
  final detail = GlobalKey();
  MessageAlert? _shownAlert;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _banner;
  ({Timeline timeline, Rect origin, bool wide})? flight;
  final query = TextEditingController();
  bool collapsed = false;
  int filter = 0;
  ChatController get chat => widget.chat;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  void _create(BuildContext source) =>
      showPanel(context: source, builder: (_) => NewConversation(chat));
  Future<void> _logout() async {
    if (await confirm(
          context,
          '退出登录？',
          '本机将保留聊天记录、附件缓存和待发消息。重新登录此账号后可继续查看。未发送的草稿会丢失。',
          '退出登录',
        ) &&
        mounted) {
      widget.logout();
    }
  }

  void _toggle() => setState(() => collapsed = !collapsed);
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, child) {
      final openId = chat.alerts.takeOpen();
      if (openId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || chat.closed || !chat.repo.rooms.containsKey(openId)) {
            return;
          }
          Navigator.of(
            context,
            rootNavigator: true,
          ).popUntil((route) => route.isFirst);
          chat.select(openId);
        });
      }
      final alert = chat.alerts.banner;
      if (_shownAlert != alert) {
        _shownAlert = alert;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || chat.closed || chat.alerts.banner != alert) return;
          if (alert == null || !chat.foreground) {
            _banner?.close();
            return;
          }
          final messenger = ScaffoldMessenger.of(context);
          messenger.removeCurrentSnackBar();
          final shown = _banner = messenger.showSnackBar(
            SnackBar(
              content: Text(
                '${alert.title}  ${alert.body}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              action: SnackBarAction(
                label: '查看',
                onPressed: () => chat.alerts.open(alert.target),
              ),
            ),
          );
          shown.closed.then((_) {
            if (!mounted || _banner != shown) return;
            _banner = null;
            if (chat.alerts.banner == alert) chat.alerts.banner = null;
          });
        });
      }
      if (chat.notice case final String text) {
        chat.notice = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(text)));
          }
        });
      }
      final width =
          MediaQuery.sizeOf(context).width -
          MediaQuery.paddingOf(context).horizontal;
      final wide = width >= 720;
      final active = chat.active;
      final showList = !wide || !collapsed;
      final sidebarWidth = width >= 900 ? 304.0 : 268.0;
      if (!showList || active != flight?.timeline || wide != flight?.wide) {
        flight = null;
      }
      final leading = wide
          ? (collapsed
                ? ToolButton(LucideIcons.panelLeft, '展开侧栏', _toggle)
                : null)
          : ToolButton(LucideIcons.arrowLeft, '返回会话', () => chat.select(null));
      final sidebar = Sidebar(
        chat,
        create: _create,
        openAccount: () =>
            AccountDrawer.show(context, chat, _logout, widget.onTheme),
        collapse: wide ? _toggle : null,
        onOpen: (t, rect) {
          if (!MediaQuery.disableAnimationsOf(context) && chat.active != t) {
            final box =
                (wide ? detail : panes).currentContext!.findRenderObject()!
                    as RenderBox;
            flight = (
              timeline: t,
              wide: wide,
              origin: rect.shift(-box.localToGlobal(Offset.zero)),
            );
          }
          chat.select(t.room.id);
        },
        query: query,
        filter: filter,
        onFilter: (v) => setState(() => filter = v),
      );
      final conversation = active == null
          ? null
          : ChatView(
              chat,
              active,
              key: ObjectKey(active),
              leading: leading,
              workspaceVisible:
                  (!wide || flight == null) &&
                  ModalRoute.isCurrentOf(context) == true,
              onBack: wide ? null : () => chat.select(null),
            );
      return Scaffold(
        backgroundColor: !wide && active == null
            ? context.ui.panel
            : context.ui.canvas,
        body: SafeArea(
          child: Column(
            children: [
              if (chat.offline)
                ColoredBox(
                  color: context.ui.soft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.wifiOff,
                          size: 16,
                          color: context.ui.muted,
                        ),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text(
                            ChatController.disconnected,
                            style: context.ui.caption.copyWith(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: chat.syncing ? null : chat.start,
                          child: const Text('重新连接'),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                key: panes,
                child: !wide
                    ? NavigatorPopHandler(
                        onPopWithResult: (_) => phone.currentState?.maybePop(),
                        // Only the root navigator flies media heroes. Measuring
                        // them here would hide the opening card for one frame.
                        child: HeroControllerScope.none(
                          child: Navigator(
                            key: phone,
                            onDidRemovePage: (_) {
                              if (chat.active != null) chat.select(null);
                            },
                            pages: [
                              MaterialPage<void>(
                                key: const ValueKey('rooms'),
                                child: sidebar,
                              ),
                              if (conversation != null)
                                ConversationPage(
                                  key: const ValueKey('chat'),
                                  origin: flight?.origin,
                                  child: conversation,
                                ),
                            ],
                          ),
                        ),
                      )
                    : ClipRect(
                        child: Row(
                          children: [
                            SlidingSidebar(
                              open: showList,
                              width: sidebarWidth,
                              child: sidebar,
                            ),
                            Expanded(
                              key: detail,
                              child: conversation != null
                                  ? SplitConversation(
                                      key: ObjectKey(active),
                                      origin: flight?.origin,
                                      onEnd: () {
                                        if (mounted &&
                                            flight?.timeline == active) {
                                          setState(() => flight = null);
                                        }
                                      },
                                      child: conversation,
                                    )
                                  : Stack(
                                      children: [
                                        if (leading != null)
                                          Positioned(
                                            top: 6,
                                            left: 8,
                                            child: leading,
                                          ),
                                        EmptyView(
                                          chat.localOnly ? '查看聊天记录' : '开始聊天',
                                          hint: chat.localOnly
                                              ? '从侧栏选择会话，查看已缓存的消息和文件'
                                              : '从左侧选择会话，或发起新的聊天',
                                          action: chat.localOnly
                                              ? null
                                              : PanelAnchor(
                                                  builder: (source) =>
                                                      FilledButton.icon(
                                                        onPressed: () =>
                                                            _create(source),
                                                        icon: const Icon(
                                                          LucideIcons.squarePen,
                                                          size: 17,
                                                        ),
                                                        label: const Text(
                                                          '新建会话',
                                                        ),
                                                      ),
                                                ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
