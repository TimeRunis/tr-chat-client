import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/message_alerts.dart';
import '../../domain/alerts.dart';
import '../../ui/controls.dart';
import '../../ui/menu_row.dart';
import '../../ui/theme.dart';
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
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(text, style: const TextStyle(fontSize: 14)),
    subtitle: hint == null ? null : Text(hint, style: context.ui.caption),
    value: value,
    onChanged: busy ? null : (v) => setState(() => update(v)),
  );

  @override
  Widget build(BuildContext context) => PanelDialog(
    '消息通知',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<AlertMode>(
          initialValue: mode,
          decoration: const InputDecoration(labelText: '推送方式'),
          items: [
            for (final item in AlertMode.values)
              DropdownMenuItem(value: item, child: Text(item.label)),
          ],
          onChanged: busy ? null : (v) => setState(() => mode = v!),
        ),
        const SizedBox(height: 10),
        Text(switch (mode) {
          AlertMode.off => '关闭后仍会保留会话未读数。',
          AlertMode.inApp =>
            Platform.isAndroid && background
                ? '使用应用时显示横幅，退到后台后通过系统通知提醒。'
                : '仅在使用应用时显示横幅。',
          AlertMode.system => '通过系统通知中心提醒，声音和振动遵循系统设置。',
          AlertMode.silent => '发送到系统通知中心，不主动播放提示音或振动。',
        }, style: context.ui.caption),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 12),
          PanelAnchor(
            builder: (source) => Material(
              color: context.ui.soft,
              borderRadius: BorderRadius.circular(12),
              child: MenuRow(
                '通知设置引导',
                leading: const Icon(LucideIcons.bell, size: 18),
                trailing: const Icon(LucideIcons.chevronRight, size: 16),
                subtitle: Text('锁屏、悬浮通知和后台用电', style: context.ui.caption),
                enabled: !busy,
                onTap: () => showPanel<void>(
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
        ],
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
        if (widget.alerts.warning case final message?) ErrorLine(message),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: busy ? null : save,
          child: busy ? const Busy() : const Text('保存'),
        ),
      ],
    ),
  );
}
