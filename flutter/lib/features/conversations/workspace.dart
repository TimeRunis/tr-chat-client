import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../ui/chat_colors.dart';
import '../../ui/message_banner.dart';
import '../../domain/timeline.dart';
import '../../ui/conversation_transition.dart';
import '../chat/chat_view.dart';
import 'cache_optimization_dialog.dart';
import 'downloads_page.dart';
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
      final pages = TrAppPageTransitions(duration);
      return ChatColors(
        values: colors,
        preset: preset,
        child: MediaQuery(
          data: media.copyWith(disableAnimations: disabled),
          child: TrMotionScope(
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
  const Workspace(this.chat, {super.key, required this.logout});
  final ChatController chat;
  final VoidCallback logout;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  final phone = GlobalKey<NavigatorState>();
  final panes = GlobalKey();
  final detail = GlobalKey();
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
      showTrPanel(context: source, builder: (_) => NewConversation(chat));
  Future<void> _logout() async {
    if (await showTrConfirm(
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
  bool _showingDownloads = false;
  ChatController? _optimizationPrompt;

  bool get _canOptimize =>
      !chat.closed &&
      chat.foreground &&
      !chat.localOnly &&
      !chat.offline &&
      chat.repo.loaded &&
      chat.repo.optimization.pending &&
      !chat.repo.optimization.running;

  void _offerOptimization() {
    if (_optimizationPrompt == chat || !_canOptimize) return;
    final owner = _optimizationPrompt = chat;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || chat != owner) return;
      if (!_canOptimize || ModalRoute.isCurrentOf(context) != true) {
        _optimizationPrompt = null;
        return;
      }
      await showCacheOptimization(context, owner.repo.optimization);
      if (mounted && owner == chat && !chat.closed) setState(() {});
    });
  }

  Future<void> _openDownloads([BuildContext? source]) async {
    if (!mounted || chat.closed || _showingDownloads) return;
    final cache = chat.repo.cache;
    if (cache == null) return;
    _showingDownloads = true;
    try {
      await showDownloads(context, cache, chat, source);
    } finally {
      _showingDownloads = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, child) {
      if (chat.alerts.takeDownloadsOpen()) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openDownloads());
      }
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
      final notice = chat.notice;
      final current = ModalRoute.isCurrentOf(context) == true;
      if (current && openId == null) _offerOptimization();
      final canShowBanner =
          current &&
          chat.foreground &&
          MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  MediaQuery.paddingOf(context).vertical >=
              300;
      final width =
          MediaQuery.sizeOf(context).width -
          MediaQuery.paddingOf(context).horizontal;
      final wide = width >= 720;
      final active = chat.active;
      final showList = !wide || !collapsed;
      final sidebarWidth = (width >= 900 ? 304.0 : 268.0) * 1.25;
      if (!showList || active != flight?.timeline || wide != flight?.wide) {
        flight = null;
      }
      final leading = wide
          ? (collapsed
                ? TrToolButton(LucideIcons.panelLeft, '展开侧栏', _toggle)
                : null)
          : TrToolButton(
              LucideIcons.arrowLeft,
              '返回会话',
              () => chat.select(null),
            );
      final sidebar = Sidebar(
        chat,
        create: _create,
        openAccount: () =>
            AccountDrawer.show(context, chat, _logout, _openDownloads),
        openDownloads: _openDownloads,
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
      // One owner for the IME space. The composer can then animate in either
      // direction when the keyboard and the emoji tray have different heights.
      final composerInsets =
          active != null &&
          !active.room.readOnly &&
          !chat.localOnly &&
          switch (Theme.of(context).platform) {
            TargetPlatform.android || TargetPlatform.iOS => true,
            _ => false,
          };
      final keyboardInset = composerInsets
          ? (MediaQuery.viewInsetsOf(context).bottom -
                    MediaQuery.viewPaddingOf(context).bottom)
                .clamp(0.0, double.infinity)
          : 0.0;
      final conversation = active == null
          ? null
          : ChatView(
              chat,
              active,
              key: ObjectKey(active),
              keyboardInset: keyboardInset,
              leading: leading,
              workspaceVisible:
                  (!wide || flight == null) &&
                  ModalRoute.isCurrentOf(context) == true,
              onBack: wide ? null : () => chat.select(null),
            );
      return Scaffold(
        resizeToAvoidBottomInset: !composerInsets,
        backgroundColor: !wide && active == null
            ? context.ui.panel
            : context.ui.canvas,
        body: SafeArea(
          maintainBottomViewPadding: composerInsets,
          child: Column(
            children: [
              if (canShowBanner && notice != null)
                MessageBanner(
                  key: ValueKey(notice),
                  title: '',
                  body: notice,
                  onClose: () => chat.clearNotice(notice),
                )
              else if (canShowBanner && alert != null)
                MessageBanner(
                  key: ObjectKey(alert),
                  title: alert.title,
                  body: alert.body,
                  onClose: () => chat.alerts.closeBanner(alert),
                  onOpen: () {
                    chat.alerts.closeBanner(alert);
                    chat.alerts.open(alert.target);
                  },
                ),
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
                              child: Padding(
                                padding: EdgeInsets.only(bottom: keyboardInset),
                                child: sidebar,
                              ),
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
                                        TrEmptyView(
                                          chat.localOnly ? '查看聊天记录' : '开始聊天',
                                          icon: LucideIcons.messagesSquare,
                                          hint: chat.localOnly
                                              ? '从侧栏选择会话，查看已缓存的消息和文件'
                                              : '从左侧选择会话，或发起新的聊天',
                                          action: chat.localOnly
                                              ? null
                                              : TrPanelAnchor(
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
