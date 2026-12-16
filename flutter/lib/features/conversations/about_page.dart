import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/update_schedule.dart';
import '../../data/app_update.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../update_dialog.dart';

String _frequency(int days) => switch (days) {
  0 => '永不',
  1 => '每天',
  _ => '每 $days 天',
};

class AboutPage extends StatefulWidget {
  const AboutPage(
    this.schedule, {
    super.key,
    this.proxy,
    this.readVersion = readInstalledVersion,
  });
  final UpdateSchedule schedule;
  final Uri? proxy;
  final Future<String> Function() readVersion;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const home = 'https://github.com/$repository';
  late final version = widget.readVersion();
  bool saving = false;

  @override
  void initState() {
    super.initState();
    if (!widget.schedule.loaded) load();
  }

  Future<void> load() async {
    try {
      await widget.schedule.load();
    } catch (_) {
      if (mounted) notice('无法读取更新设置，点击自动检查更新可重试');
    }
  }

  void notice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> chooseInterval(BuildContext source) async {
    final schedule = widget.schedule;
    if (!schedule.loaded) return load();
    final days = await showPanel<int>(
      context: source,
      builder: (_) => _IntervalPicker(schedule.days),
    );
    if (!mounted || days == null || days == schedule.days) return;
    setState(() => saving = true);
    try {
      await schedule.setDays(days);
    } catch (_) {
      if (mounted) notice('无法保存更新设置，请重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> copy(String url, String success) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) notice(success);
    } catch (_) {
      if (mounted) notice('无法复制链接');
    }
  }

  Future<void> open(String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // A browser may not be registered on this device.
    }
    if (mounted) await copy(url, '无法打开浏览器，链接已复制');
  }

  String lastChecked(DateTime? time) {
    if (time == null) return '从 GitHub 获取最新版本';
    String two(int value) => value.toString().padLeft(2, '0');
    return '上次检查 ${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final schedule = widget.schedule;
    return Scaffold(
      appBar: AppBar(title: Text('关于', style: ui.title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                const Center(child: BrandMark(size: 74)),
                const SizedBox(height: 12),
                Text('TR Chat', style: ui.heading, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                FutureBuilder<String>(
                  future: version,
                  builder: (_, snapshot) {
                    final number = appBuildNumber;
                    return Text(
                      snapshot.hasError
                          ? '无法读取当前版本'
                          : snapshot.data == null
                          ? '正在读取版本…'
                          : '版本 ${snapshot.data}${number == null || number.isEmpty ? '' : ' ($number)'}',
                      style: ui.caption,
                      textAlign: TextAlign.center,
                    );
                  },
                ),
                const SizedBox(height: 24),
                ListenableBuilder(
                  listenable: schedule,
                  builder: (_, _) => _Section([
                    _Row(
                      LucideIcons.refreshCw,
                      '检查更新',
                      detail: lastChecked(schedule.checkedAt),
                      onTap: () => UpdateDialog.show(
                        context,
                        widget.proxy,
                        schedule: schedule,
                      ),
                    ),
                    PanelAnchor(
                      builder: (source) => _Row(
                        LucideIcons.calendarDays,
                        '自动检查更新',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              schedule.loaded
                                  ? _frequency(schedule.days)
                                  : '重新读取',
                              style: TextStyle(color: context.accent),
                            ),
                            const SizedBox(width: 6),
                            const Icon(LucideIcons.chevronDown, size: 16),
                          ],
                        ),
                        onTap: saving ? null : () => chooseInterval(source),
                      ),
                    ),
                    _Row(
                      LucideIcons.history,
                      '版本记录',
                      onTap: () => open(releases),
                    ),
                  ]),
                ),
                const SizedBox(height: 18),
                _Section([
                  _Row(
                    LucideIcons.codeXml,
                    '项目仓库',
                    detail: repository,
                    trailing: ToolButton(
                      LucideIcons.copy,
                      '复制仓库地址',
                      () => copy(home, '仓库地址已复制'),
                    ),
                    onTap: () => open(home),
                  ),
                  _Row(
                    LucideIcons.messageSquarePlus,
                    '问题反馈',
                    detail: '在 GitHub 提交问题或建议',
                    onTap: () => open('$home/issues'),
                  ),
                  _Row(
                    LucideIcons.bookOpen,
                    '开源许可',
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'TR Chat',
                      applicationIcon: const BrandMark(),
                      applicationVersion: appBuildName,
                    ),
                  ),
                ]),
                const SizedBox(height: 24),
                Text(
                  'Made with Flutter · TimeRunis',
                  style: ui.caption,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.rows);
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) => Material(
    color: context.ui.panel,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index != 0) const Divider(indent: 54, endIndent: 16),
          row,
        ],
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row(
    this.icon,
    this.title, {
    this.detail,
    this.trailing,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: context.accent, size: 19),
    title: Text(title, style: const TextStyle(fontSize: 15)),
    subtitle: detail == null ? null : Text(detail!, style: context.ui.caption),
    trailing:
        trailing ??
        Icon(LucideIcons.chevronRight, size: 16, color: context.ui.muted),
    onTap: onTap,
  );
}

class _IntervalPicker extends StatefulWidget {
  const _IntervalPicker(this.days);
  final int days;

  @override
  State<_IntervalPicker> createState() => _IntervalPickerState();
}

class _IntervalPickerState extends State<_IntervalPicker> {
  static const presets = [1, 3, 7, 30, 0];
  late bool custom = !presets.contains(widget.days);
  late int? days = presets.contains(widget.days) ? null : widget.days;
  bool get valid =>
      days != null && days! > 0 && days! <= UpdateSchedule.maxDays;

  @override
  Widget build(BuildContext context) => PanelDialog(
    '自动检查更新',
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final value in presets)
          ListTile(
            title: Text(_frequency(value)),
            trailing: value == widget.days
                ? Icon(LucideIcons.check, color: context.accent, size: 18)
                : null,
            onTap: () => Navigator.pop(context, value),
          ),
        if (!custom)
          ListTile(
            title: const Text('自定义天数'),
            trailing: const Icon(LucideIcons.chevronRight, size: 16),
            onTap: () => setState(() => custom = true),
          )
        else ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: days?.toString(),
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '自定义天数',
                    hintText: '1–${UpdateSchedule.maxDays}',
                    suffixText: '天',
                  ),
                  onChanged: (v) => setState(() => days = int.tryParse(v)),
                  onFieldSubmitted: (_) {
                    if (valid) Navigator.pop(context, days);
                  },
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, days) : null,
                child: const Text('保存'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Text('选择「永不」后，仍可手动检查更新。', style: context.ui.caption),
      ],
    ),
  );
}
