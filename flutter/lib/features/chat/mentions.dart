import 'package:material_ui/material_ui.dart';

import '../../ui/theme.dart';

class Mentions {
  final String me;
  final RegExp pattern;
  Mentions(this.me, Iterable<String> names)
    : pattern = _pattern({me, ...names});
  static RegExp _pattern(Set<String> names) {
    final sorted = names.where((s) => s.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return RegExp(
      '[@＠](${sorted.map(RegExp.escape).join('|')})(?![a-zA-Z0-9_])',
    );
  }

  Widget render(
    BuildContext context,
    String text,
    TextStyle style, {
    EditableTextContextMenuBuilder? toolbar,
  }) {
    Widget menu(BuildContext context, EditableTextState state) =>
        toolbar?.call(context, state) ??
        AdaptiveTextSelectionToolbar.editableText(editableTextState: state);
    if (!text.contains(RegExp('[@＠]'))) {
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
      final color = lightText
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
