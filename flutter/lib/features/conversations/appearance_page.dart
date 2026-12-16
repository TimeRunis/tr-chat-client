import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/appearance.dart';
import '../../ui/chat_colors.dart';
import '../../ui/controls.dart';
import '../../ui/color_picker.dart';
import '../../ui/theme.dart';

class AppearancePage extends StatefulWidget {
  const AppearancePage(this.appearance, {super.key, required this.dark});
  final Appearance appearance;
  final bool dark;

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  late final colors = Map.of(widget.appearance.colors);
  static const presets = ['light', 'dark', 'custom'];
  late String preset = widget.appearance.custom
      ? 'custom'
      : widget.appearance.mode == ThemeMode.system
      ? (widget.dark ? 'dark' : 'light')
      : widget.appearance.mode.name;
  bool saving = false;
  String? error;

  Future<void> save() async {
    setState(() => saving = true);
    try {
      final follow =
          widget.appearance.mode == ThemeMode.system &&
          !widget.appearance.custom &&
          preset == MediaQuery.platformBrightnessOf(context).name;
      await widget.appearance.save(
        colors,
        custom: preset == 'custom',
        mode: preset == 'custom' || follow
            ? ThemeMode.system
            : ThemeMode.values.byName(preset),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '保存颜色失败，请重试';
          saving = false;
        });
      }
    }
  }

  Future<void> edit(BuildContext source, ChatColor slot, Color current) async {
    final value = await showPanel<Color>(
      context: source,
      builder: (_) => _Picker(slot.label, current),
    );
    if (value != null && mounted) {
      setState(() => colors[slot.key(preset)] = value.toARGB32());
    }
  }

  Widget preview(BuildContext context) {
    final accent = context.chatColor(ChatColor.accent);
    return Container(
      decoration: BoxDecoration(
        color: context.chatColor(ChatColor.background),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.ui.line),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          for (final (mine, text) in [(false, '明天一起去看展吗？'), (true, '好啊，十点见！')])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: TextBubble(
                  mine: mine,
                  builder: (style) => Text(text, style: style),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: BoxDecoration(
              color: context.ui.canvas,
              border: Border.all(color: context.ui.line),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Expanded(child: Text('输入消息…', style: context.ui.caption)),
                CircleAvatar(
                  radius: 16,
                  backgroundColor: accent,
                  child: Icon(
                    LucideIcons.arrowUp,
                    size: 17,
                    color: readableOn(accent),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('自定义外观', style: context.ui.title),
      actions: [
        TextButton(
          onPressed: saving ? null : save,
          child: saving ? const Busy() : const Text('保存'),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Tabs(
                const ['浅色配色', '深色配色', '自定义预设'],
                presets.indexOf(preset),
                (index) => setState(() => preset = presets[index]),
              ),
              const SizedBox(height: 16),
              Theme(
                data: chatTheme(preset, colors),
                child: ChatColors(
                  values: Map.of(colors),
                  preset: preset,
                  child: Builder(
                    builder: (sample) {
                      return Column(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: sample.ui.panel,
                              borderRadius: BorderRadius.circular(22),
                            ),
                            padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    const SizedBox(width: 10),
                                    Icon(
                                      LucideIcons.messagesSquare,
                                      size: 16,
                                      color: sample.accent,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '外观预览',
                                      style: sample.ui.caption.copyWith(
                                        color: sample.ui.ink,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                preview(sample),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Theme(
                            data: Theme.of(context),
                            child: Column(
                              children: [
                                for (final role in ChatColor.values)
                                  PanelAnchor(
                                    builder: (source) => ListTile(
                                      onTap: saving
                                          ? null
                                          : () => edit(
                                              source,
                                              role,
                                              sample.chatColor(role),
                                            ),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 6,
                                          ),
                                      leading: _Swatch(sample.chatColor(role)),
                                      title: Text(
                                        role.label,
                                        style: const TextStyle(fontSize: 15),
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '#${_hex(sample.chatColor(role))}',
                                            style: context.ui.caption,
                                          ),
                                          const SizedBox(width: 10),
                                          const Icon(
                                            LucideIcons.chevronRight,
                                            size: 16,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const Divider(),
              if (error != null) ErrorLine(error!),
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                        for (final slot in ChatColor.values) {
                          colors.remove(slot.key(preset));
                        }
                      }),
                child: const Text('恢复当前配色默认值'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _hex(Color color) =>
    color.toARGB32().toRadixString(16).substring(2).toUpperCase();

class _Swatch extends StatelessWidget {
  const _Swatch(this.color, {this.selected = false});
  final Color color;
  final bool selected;
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      border: Border.all(color: context.ui.ink.withValues(alpha: .14)),
    ),
    child: selected
        ? Icon(LucideIcons.check, color: readableOn(color), size: 18)
        : null,
  );
}

class _Picker extends StatefulWidget {
  const _Picker(this.label, this.value);
  final String label;
  final Color value;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final hex = TextEditingController(text: _hex(widget.value));
  late HSVColor hsv = HSVColor.fromColor(widget.value);
  Color get color => hsv.toColor();
  void update(HSVColor value) => setState(() {
    hsv = value;
    hex.text = _hex(color);
  });
  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PanelDialog(
    widget.label,
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColorPicker(value: hsv, onChanged: update),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final value in const [
              0xffffff,
              0xf4f5f7,
              0xe3edfb,
              0xd8f5e6,
              0xffe9cf,
              0xf8dfe6,
              0xe9dffc,
              0x97bffa,
              0x39816b,
              0x202020,
              0x303b48,
              0x345bb0,
            ])
              Builder(
                builder: (_) {
                  final item = Color(0xff000000 | value);
                  return IconButton(
                    tooltip: '#${_hex(item)}',
                    onPressed: () => update(HSVColor.fromColor(item)),
                    icon: _Swatch(item, selected: item == color),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          controller: hex,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[a-fA-F0-9]')),
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: InputDecoration(
            labelText: '颜色代码',
            prefixText: '#',
            suffixIcon: Padding(
              padding: const EdgeInsets.all(8),
              child: _Swatch(color),
            ),
          ),
          onChanged: (v) => setState(() {
            if (v.length == 6) {
              hsv = HSVColor.fromColor(
                Color(0xff000000 | int.parse(v, radix: 16)),
              );
            }
          }),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: hex.text.length == 6
              ? () => Navigator.pop(context, color)
              : null,
          child: const Text('应用颜色'),
        ),
      ],
    ),
  );
}
