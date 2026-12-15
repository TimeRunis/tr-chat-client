import 'package:material_ui/material_ui.dart';

import 'theme.dart';

enum ChatColor {
  accent('主题色'),
  mine('我的气泡'),
  other('对方气泡'),
  background('聊天背景');

  const ChatColor(this.label);
  final String label;
  String key(bool dark) => '${dark ? "dark" : "light"}.$name';
}

Color readableOn(Color background) {
  final l = background.computeLuminance();
  if (l > .27) return const Color(0xff202020);
  if (l > .179) return Colors.black;
  return Colors.white;
}

class ChatColors extends InheritedWidget {
  const ChatColors({super.key, required this.values, required super.child});
  final Map<String, int> values;
  @override
  bool updateShouldNotify(ChatColors oldWidget) => values != oldWidget.values;
}

extension ChatPalette on BuildContext {
  Color chatColor(ChatColor role) {
    final palette = ui;
    final color = dependOnInheritedWidgetOfExactType<ChatColors>()
        ?.values[role.key(palette.dark)];
    if (color != null) return Color(color);
    return switch (role) {
      ChatColor.accent => palette.ink,
      ChatColor.mine =>
        palette.dark ? const Color(0xff303b48) : const Color(0xffe3edfb),
      ChatColor.other => palette.soft,
      ChatColor.background => palette.canvas,
    };
  }
}

class TextBubble extends StatelessWidget {
  const TextBubble({super.key, required this.mine, required this.builder});
  final bool mine;
  final Widget Function(TextStyle) builder;
  @override
  Widget build(BuildContext context) {
    final color = context.chatColor(mine ? ChatColor.mine : ChatColor.other);
    final ink = readableOn(color);
    final background = context.chatColor(ChatColor.background);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18).copyWith(
          topLeft: mine ? null : const Radius.circular(6),
          topRight: mine ? const Radius.circular(6) : null,
        ),
        border:
            (color.computeLuminance() - background.computeLuminance()).abs() <
                .012
            ? Border.all(color: ink.withValues(alpha: .18))
            : null,
      ),
      child: builder(TextStyle(fontSize: 16, height: 1.55, color: ink)),
    );
  }
}
