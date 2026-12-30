import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/message_alerts.dart';
import '../../domain/alerts.dart';
import 'notification_guide.dart';

class NotificationSettings extends StatefulWidget {
  const NotificationSettings(this.alerts, {super.key});
  final MessageAlerts alerts;
  @override
  State<NotificationSettings> createState() => _NotificationSettingsState();
}

class _NotificationSettingsState extends State<NotificationSettings> {
  late final initial = widget.alerts.settings;
  late AlertMode mode = initial.mode;
  late bool groups = initial.groups,
      direct = initial.direct,
      preview = initial.preview,
      background = initial.background;
  bool busy = false;

  Future<void> save() async {
    setState(() => busy = true);
    final saved = await widget.alerts.save(
      AlertSettings(
        mode: mode,
        direct: direct,
        groups: groups,
        preview: preview,
        background: background,
      ),
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => busy = false);
    }
  }

  Widget option(
    String text,
    bool value,
    ValueChanged<bool> update, {
    String? hint,
  }) => TrSwitch(
    text,
    subtitle: hint,
    value: value,
    onChanged: busy ? null : (v) => setState(() => update(v)),
  );

  @override
  Widget build(BuildContext context) => TrPanelDialog(
    '消息通知',
    TrColumn(
      padding: EdgeInsets.zero,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText('推送方式', style: context.ui.title),
        TrSelect<AlertMode>(
          value: mode,
          options: {for (final item in AlertMode.values) item: item.label},
          onChanged: busy ? null : (v) => setState(() => mode = v),
        ),
        TrText(switch (mode) {
          AlertMode.off => '关闭后仍会保留会话未读数。',
          AlertMode.inApp =>
            Platform.isAndroid && background
                ? '使用应用时显示横幅，退到后台后通过系统通知提醒。'
                : '仅在使用应用时显示横幅。',
          AlertMode.system => '通过系统通知中心提醒，声音和振动遵循系统设置。',
          AlertMode.silent => '发送到系统通知中心，不主动播放提示音或振动。',
        }, style: context.ui.caption),
        if (Platform.isAndroid)
          TrPanelAnchor(
            builder: (source) => Material(
              color: context.ui.soft,
              borderRadius: BorderRadius.circular(
                context.trAdaptive.componentSize(12),
              ),
              child: TrMenuRow(
                '通知设置引导',
                leading: const TrIcon(LucideIcons.bell, size: 18),
                trailing: const TrIcon(LucideIcons.chevronRight, size: 16),
                subtitle: TrText('锁屏、悬浮通知和后台用电', style: context.ui.caption),
                enabled: !busy,
                onTap: () => showTrPanel<void>(
                  context: source,
                  builder: (_) => NotificationGuide(
                    mode: mode,
                    background: background,
                    hasSources: direct || groups,
                  ),
                ),
              ),
            ),
          ),
        if (mode != AlertMode.off) ...[
          option('私聊消息', direct, (v) => direct = v),
          option('群聊消息', groups, (v) => groups = v),
          option('显示消息内容', preview, (v) => preview = v, hint: '关闭后隐藏会话名称和正文'),
          if (mode.external || !Platform.isIOS)
            option(
              Platform.isIOS ? '后台刷新' : '后台保持连接',
              background,
              (v) => background = v,
              hint: Platform.isAndroid
                  ? '通过前台服务保持连接，通知栏会显示静默提示。系统省电策略仍可能中断连接。'
                  : Platform.isIOS
                  ? '由 iOS 安排后台检查时间，消息可能延迟。'
                  : '窗口最小化或切换到其他应用时继续接收。关闭程序后停止。',
            ),
        ],
        if (widget.alerts.warning case final message?) TrErrorLine(message),
        TrButton('保存', onPressed: save, loading: busy),
      ],
    ),
  );
}
