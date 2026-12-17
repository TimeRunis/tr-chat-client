import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/android_notification_settings.dart';
import '../../domain/alerts.dart';
import '../../ui/controls.dart';
import '../../ui/menu_row.dart';
import '../../ui/theme.dart';

class NotificationGuide extends StatefulWidget {
  const NotificationGuide({
    super.key,
    required this.mode,
    required this.background,
    required this.hasSources,
  });

  final AlertMode mode;
  final bool background, hasSources;

  @override
  State<NotificationGuide> createState() => _NotificationGuideState();
}

class _NotificationGuideState extends State<NotificationGuide>
    with WidgetsBindingObserver {
  late final settings = AndroidNotificationSettings(
    silent: widget.mode == AlertMode.silent,
  );
  Map<String, bool?> status = const {};
  bool opening = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    try {
      final current = await settings.status();
      if (!mounted) return;
      setState(() {
        status = current;
        error = null;
      });
    } on Exception {
      if (mounted) setState(() => error = '无法读取系统状态，请点开各项手动检查。');
    }
  }

  Future<void> open(NotificationPage page) async {
    if (opening) return;
    setState(() => opening = true);
    bool opened = false;
    try {
      opened = await settings.open(
        page,
        createChannel: status['channels'] == true && status['exists'] == false,
      );
    } on Exception {
      // Some Android variants have no activity for individual settings.
    }
    if (!mounted) return;
    setState(() {
      opening = false;
      if (!opened) {
        error =
            '无法直接打开，请在系统设置中查找「${page == NotificationPage.dnd ? '勿扰模式' : 'TR Chat'}」。';
      }
    });
  }

  String get intro {
    if (widget.mode == AlertMode.off) return '请先回到「消息通知」选择推送方式并保存。';
    if (!widget.hasSources) return '请先启用「私聊消息」或「群聊消息」并保存。';
    if (!widget.background) return '如需锁屏接收消息，请开启「后台保持连接」并保存。';
    if (widget.mode == AlertMode.silent) return '当前选择了静默通知。如需声音和振动，请改用「系统通知」。';
    return '点开下方各项检查系统设置。返回后会刷新可读取的状态。';
  }

  Widget item(
    NotificationPage page,
    String title,
    String hint, {
    bool warning = false,
  }) => MenuRow(
    title,
    subtitle: Text(
      hint,
      style: context.ui.caption.copyWith(
        color: warning ? context.ui.danger : null,
      ),
    ),
    trailing: const Icon(LucideIcons.externalLink, size: 16),
    onTap: () => open(page),
  );

  @override
  Widget build(BuildContext context) {
    final blocked = status['blocked'] == true;
    final hidden = status['hidden'] == true;
    final channel = settings.channel.name;
    return PanelDialog(
      '通知设置引导',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(intro, style: context.ui.caption),
          const SizedBox(height: 12),
          Material(
            color: context.ui.soft,
            borderRadius: BorderRadius.circular(14),
            child: Column(
              children: [
                item(NotificationPage.app, '应用通知', switch (status['allowed']) {
                  false => '系统已关闭通知，请开启「允许通知」。',
                  true => '已允许通知。请同时检查锁屏和悬浮通知。',
                  null => '允许 TR Chat 发送通知，并开启锁屏通知。',
                }, warning: status['allowed'] == false),
                if (status['channels'] != false)
                  item(
                    NotificationPage.channel,
                    '$channel · 锁屏显示',
                    blocked
                        ? '此分类已关闭。请先允许通知，再检查锁屏选项。'
                        : hidden
                        ? '此分类已隐藏锁屏通知，请允许在锁屏上显示。'
                        : '请单独检查「在锁定屏幕上」，允许显示通知，可隐藏内容。'
                              '${widget.mode == AlertMode.silent ? '' : '悬浮、声音和振动也可在这里设置。'}',
                    warning: blocked || hidden,
                  ),
                item(
                  NotificationPage.battery,
                  '后台用电',
                  status['restricted'] == true
                      ? '系统限制了后台运行。请允许 TR Chat 在后台运行。'
                      : status['exempt'] == true
                      ? '已免除电池优化。若息屏后仍掉线，请检查系统的后台管理。'
                      : '息屏后掉线时，可将 TR Chat 的省电策略设为「不限制」，这可能增加耗电。',
                  warning: status['restricted'] == true,
                ),
                item(NotificationPage.dnd, '勿扰模式', switch (status['dnd']) {
                  true => '勿扰模式可能拦截提醒。可在允许的应用中添加 TR Chat。',
                  false => '当前未开启勿扰模式。',
                  null => '检查勿扰模式是否限制 TR Chat 的提醒。',
                }),
              ],
            ),
          ),
          if (error case final message?) ErrorLine(message),
          const SizedBox(height: 12),
          Text(
            '检查后，用主页键或手势回到桌面，锁屏接收一条新消息，确认解锁前能看到提醒。',
            style: context.ui.caption,
          ),
        ],
      ),
    );
  }
}
