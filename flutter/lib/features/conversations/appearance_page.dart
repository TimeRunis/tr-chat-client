import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/appearance.dart';
import '../../ui/chat_colors.dart';

class AppearancePage extends StatefulWidget {
  const AppearancePage(this.appearance, {super.key});
  final Appearance appearance;

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  late final colors = Map.of(widget.appearance.colors);
  static const choices = ['system', 'light', 'dark', 'custom'];
  late String choice = widget.appearance.custom
      ? 'custom'
      : widget.appearance.mode.name;
  bool saving = false;
  String? error;

  Future<void> save() async {
    setState(() => saving = true);
    try {
      await widget.appearance.save(
        colors,
        custom: choice == 'custom',
        mode: choice == 'custom'
            ? ThemeMode.system
            : ThemeMode.values.byName(choice),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '保存外观失败，请重试';
          saving = false;
        });
      }
    }
  }

  Future<void> edit(
    BuildContext source,
    String preset,
    ChatColor slot,
    Color current,
  ) async {
    final value = await showTrPanel<Color>(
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
      child: TrColumn(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (mine, text) in [(false, '明天一起去看展吗？'), (true, '好啊，十点见！')])
            Align(
              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: TextBubble(
                mine: mine,
                builder: (style) => Text(text, style: style),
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
  Widget build(BuildContext context) {
    final preset = choice == 'system'
        ? MediaQuery.platformBrightnessOf(context).name
        : choice;
    return Scaffold(
      appBar: AppBar(
        title: Text('外观设置', style: context.ui.title),
        actions: [
          TextButton(
            onPressed: saving ? null : save,
            child: saving ? const TrBusy() : const Text('保存'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              child: TrColumn(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('主题', style: context.ui.title),
                  TrTabs(
                    const ['跟随系统', '浅色', '深色', '自定义预设'],
                    choices.indexOf(choice),
                    (index) {
                      if (!saving) setState(() => choice = choices[index]);
                    },
                  ),
                  Theme(
                    data: chatTheme(preset, colors),
                    child: ChatColors(
                      values: Map.of(colors),
                      preset: preset,
                      child: Builder(
                        builder: (sample) {
                          return TrColumn(
                            padding: EdgeInsets.zero,
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: sample.ui.panel,
                                  borderRadius: BorderRadius.circular(22),
                                ),
                                child: TrColumn(
                                  padding: const EdgeInsets.fromLTRB(
                                    6,
                                    10,
                                    6,
                                    6,
                                  ),
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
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
                                          choice == 'system'
                                              ? '外观预览 · 当前为${preset == 'dark' ? '深色' : '浅色'}'
                                              : '外观预览',
                                          style: sample.ui.caption.copyWith(
                                            color: sample.ui.ink,
                                          ),
                                        ),
                                      ],
                                    ),
                                    preview(sample),
                                  ],
                                ),
                              ),
                              Theme(
                                data: Theme.of(context),
                                child: TrColumn(
                                  padding: EdgeInsets.zero,
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final role in ChatColor.values)
                                      TrPanelAnchor(
                                        builder: (source) => TrRow(
                                          onTap: saving
                                              ? null
                                              : () => edit(
                                                  source,
                                                  preset,
                                                  role,
                                                  sample.chatColor(role),
                                                ),
                                          leading: _Swatch(
                                            sample.chatColor(role),
                                          ),
                                          title: Text(
                                            role.label,
                                            style: const TextStyle(
                                              fontSize: 15,
                                            ),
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
                  const TrDivider(spacing: 0),
                  if (error != null) TrErrorLine(error!),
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
      ),
    );
  }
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
  Widget build(BuildContext context) => TrPanelDialog(
    widget.label,
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrColorPicker(value: hsv, onChanged: update),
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
