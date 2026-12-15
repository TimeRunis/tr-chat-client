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

// Keep the chosen color for fills. On light or dark surfaces, adjust only
// the foreground tone until labels retain a readable contrast.
Color readableAccent(Color color, Color surface) {
  final background = surface.computeLuminance();
  final target = readableOn(surface);
  for (int i = 0; i <= 20; i++) {
    final candidate = Color.lerp(color, target, i / 20)!;
    final l = candidate.computeLuminance();
    final contrast = (l + .05) / (background + .05);
    if (contrast >= 4.5 || contrast <= 1 / 4.5) return candidate;
  }
  return target;
}

ThemeData chatTheme(ThemeData base, Map<String, int> values) {
  final ui = Palette(base.brightness == Brightness.dark);
  final value = values[ChatColor.accent.key(ui.dark)];
  if (value == null) return base;
  final fill = Color(value);
  final onFill = readableOn(fill);
  final accent = readableAccent(fill, ui.panel);
  final soft = Color.alphaBlend(
    accent.withValues(alpha: ui.dark ? .21 : .12),
    ui.canvas,
  );
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      primary: accent,
      onPrimary: readableOn(accent),
      secondary: accent,
      onSecondary: readableOn(accent),
      secondaryContainer: soft,
      onSecondaryContainer: accent,
      primaryContainer: soft,
      onPrimaryContainer: accent,
    ),
    hoverColor: accent.withValues(alpha: .08),
    focusColor: accent.withValues(alpha: .12),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionHandleColor: accent,
      selectionColor: accent.withValues(alpha: .26),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: accent,
      textColor: readableOn(accent),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: accent, width: 1.4),
        borderRadius: BorderRadius.circular(13),
      ),
      prefixIconColor: accent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.merge(
        FilledButton.styleFrom(backgroundColor: fill, foregroundColor: onFill),
      ),
    ),
  );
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
    final settings = dependOnInheritedWidgetOfExactType<ChatColors>()?.values;
    final color = settings?[role.key(palette.dark)];
    if (color != null) return Color(color);
    final custom = settings?[ChatColor.accent.key(palette.dark)];
    if (custom != null && role == ChatColor.mine) {
      return Color.alphaBlend(
        Color(custom).withValues(alpha: palette.dark ? .36 : .16),
        palette.canvas,
      );
    }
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
    // EditableText excludes its handles and toolbar from outside taps. Allow
    // touches on the padding of this bubble without losing the selection.
    return Actions(
      actions: {
        EditableTextTapOutsideIntent:
            CallbackAction<EditableTextTapOutsideIntent>(
              onInvoke: (intent) {
                final box = context.findRenderObject() as RenderBox?;
                if (box == null ||
                    !box.size.contains(
                      box.globalToLocal(intent.pointerDownEvent.position),
                    )) {
                  intent.focusNode.unfocus();
                }
                return null;
              },
            ),
      },
      child: Container(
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
      ),
    );
  }
}
