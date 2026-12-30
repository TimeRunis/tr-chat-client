import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../ui/bubble_menu.dart';
import '../../domain/mentions.dart';

class Mentions extends MentionMatcher {
  Mentions(super.me, super.names);

  Widget render(
    BuildContext context,
    String text,
    TextStyle style, {
    EditableTextContextMenuBuilder? toolbar,
  }) {
    Widget menu(BuildContext context, EditableTextState state) =>
        toolbar?.call(context, state) ?? BubbleMenu.selection(state);
    if (me.isEmpty || !text.contains(RegExp('[@＠]'))) {
      return SelectableText(text, style: style, contextMenuBuilder: menu);
    }
    final spans = <InlineSpan>[];
    var start = 0;
    final ui = context.ui;
    for (final m in pattern.allMatches(text)) {
      if (m.start > start) {
        spans.add(TextSpan(text: text.substring(start, m.start)));
      }
      final mine = m[1] == me;
      final lightText = (style.color ?? ui.ink).computeLuminance() > .5;
      final color = context.accent != ui.ink
          ? Color.lerp(
              context.accent,
              lightText ? Colors.white : Colors.black,
              .48,
            )!
          : lightText
          ? const Color(0xffc5e1ff)
          : const Color(0xff143875);
      spans.add(
        TextSpan(
          text: m[0],
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            backgroundColor: mine ? color.withValues(alpha: .16) : null,
          ),
        ),
      );
      start = m.end;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return SelectableText.rich(
      TextSpan(children: spans),
      style: style,
      contextMenuBuilder: menu,
    );
  }
}
