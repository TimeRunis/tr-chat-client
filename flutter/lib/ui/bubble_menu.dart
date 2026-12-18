import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'motion.dart';
import 'theme.dart';

typedef BubbleOption = ({
  String label,
  IconData icon,
  VoidCallback onTap,
  bool danger,
});

Future<T?> showBubbleMenu<T>(
  BuildContext context,
  Offset position,
  List<BubbleOption> Function(ValueChanged<T> choose) options,
) {
  final overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()!
          as RenderBox;
  final anchor = overlay.globalToLocal(position);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭消息菜单',
    barrierColor: Colors.transparent,
    transitionDuration: context.feedbackTime,
    pageBuilder: (ctx, _, _) => BubbleMenu(
      options((choice) => Navigator.pop(ctx, choice)),
      above: anchor,
      below: anchor,
    ),
  );
}

class BubbleMenu extends StatelessWidget {
  const BubbleMenu(
    this.options, {
    super.key,
    required this.above,
    required this.below,
  });
  factory BubbleMenu.selection(
    EditableTextState state, {
    List<BubbleOption> actions = const [],
  }) {
    final anchors = state.contextMenuAnchors;
    final value = state.textEditingValue;
    final range = value.selection;
    final selected = range.isValid && !range.isCollapsed;
    return BubbleMenu(
      [
        if (selected)
          (
            label: '复制',
            icon: LucideIcons.copy,
            danger: false,
            onTap: () {
              state.copySelection(SelectionChangedCause.toolbar);
              state.hideToolbar();
            },
          ),
        if (!selected || range.end - range.start != value.text.length)
          (
            label: '全选',
            icon: LucideIcons.textSelect,
            danger: false,
            onTap: () => state.selectAll(SelectionChangedCause.toolbar),
          ),
        ...actions,
      ],
      above: anchors.primaryAnchor,
      below: anchors.secondaryAnchor ?? anchors.primaryAnchor,
    );
  }

  final Offset above, below;
  final List<BubbleOption> options;
  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final top = MediaQuery.paddingOf(context).top + 8;
    final origin = Offset(8, top);
    return Padding(
      padding: EdgeInsets.fromLTRB(8, top, 8, 8),
      child: CustomSingleChildLayout(
        delegate: TextSelectionToolbarLayoutDelegate(
          anchorAbove: above - origin - const Offset(0, 10),
          anchorBelow: below - origin + const Offset(0, 10),
        ),
        child: Material(
          color: ui.canvas,
          elevation: 6,
          shadowColor: Colors.black38,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: ui.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Wrap(
              children: [
                for (final item in options)
                  InkWell(
                    onTap: item.onTap,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            size: 18,
                            color: item.danger ? ui.danger : context.accent,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.label,
                            style: ui.caption.copyWith(
                              color: item.danger ? ui.danger : ui.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
