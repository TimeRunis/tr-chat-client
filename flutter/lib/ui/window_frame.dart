import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'theme.dart';

enum WindowCloseAction { ask, tray, quit }

typedef WindowCloseChoice = ({WindowCloseAction action, bool remember});

class WindowCloseDialog extends StatefulWidget {
  const WindowCloseDialog({super.key});

  @override
  State<WindowCloseDialog> createState() => _WindowCloseDialogState();
}

class _WindowCloseDialogState extends State<WindowCloseDialog> {
  bool remember = false;

  void select(WindowCloseAction action) => Navigator.pop<WindowCloseChoice>(
    context,
    (action: action, remember: remember),
  );

  @override
  Widget build(BuildContext context) => PanelDialog(
    '关闭 TR Chat',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('收起后应用会继续运行。点击系统托盘中的 TR Chat 图标即可重新打开。'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('记住我的选择'),
          subtitle: const Text('可在「通用设置」中修改'),
          value: remember,
          onChanged: (value) => setState(() => remember = value == true),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          autofocus: true,
          onPressed: () => select(WindowCloseAction.tray),
          icon: const Icon(LucideIcons.minimize2, size: 17),
          label: const Text('收起到托盘'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: context.ui.danger),
          onPressed: () => select(WindowCloseAction.quit),
          icon: const Icon(LucideIcons.power, size: 17),
          label: const Text('直接退出'),
        ),
      ],
    ),
  );
}

class WindowFrame extends StatelessWidget {
  const WindowFrame({
    super.key,
    required this.maximized,
    required this.onMinimize,
    required this.onToggle,
    required this.onClose,
    required this.child,
  });
  final bool maximized;
  final VoidCallback onMinimize, onToggle, onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final media = MediaQuery.of(context);
    // Keep the outer dimensions in sync with FrameHit in win32_window.cpp.
    const height = 40.0;
    Widget button(
      IconData icon,
      String label,
      VoidCallback action, {
      bool close = false,
    }) => SizedBox(
      width: 44,
      height: height,
      child: Center(
        child: IconButton(
          tooltip: label,
          onPressed: action,
          style:
              IconButton.styleFrom(
                foregroundColor: ui.ink,
                minimumSize: const Size(36, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ).copyWith(
                backgroundColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.pressed)) {
                    return close ? ui.danger : ui.selected;
                  }
                  if (states.contains(WidgetState.hovered)) {
                    return close ? const Color(0xffc83838) : ui.selected;
                  }
                  return null;
                }),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) =>
                      close &&
                          (states.contains(WidgetState.hovered) ||
                              states.contains(WidgetState.pressed))
                      ? Colors.white
                      : ui.ink,
                ),
              ),
          icon: Icon(icon, size: close ? 17 : 15),
        ),
      ),
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: maximized
            ? null
            : Border.all(
                color: ui.ink.withValues(alpha: ui.dark ? .22 : .17),
                width: 0,
              ),
        borderRadius: BorderRadius.circular(maximized ? 0 : 8),
      ),
      // Let caption tooltips paint above the entire navigator. A title-bar
      // sized overlay clips the tooltip where it crosses into the chat.
      child: Overlay.wrap(
        child: Column(
          children: [
            SizedBox(
              height: height,
              child: TooltipTheme(
                data: TooltipTheme.of(context).copyWith(
                  preferBelow: true,
                  verticalOffset: 26,
                  textStyle: ui.caption.copyWith(color: ui.canvas),
                  decoration: BoxDecoration(
                    color: ui.ink,
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                child: Material(
                  color: ui.panel,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: ui.line)),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 15),
                        const BrandMark(size: 22),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'TR Chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui.title.copyWith(
                              fontSize: 13,
                              letterSpacing: -.2,
                            ),
                          ),
                        ),
                        button(LucideIcons.minus, '最小化', onMinimize),
                        button(
                          maximized ? LucideIcons.copy : LucideIcons.square,
                          maximized ? '还原' : '最大化',
                          onToggle,
                        ),
                        button(LucideIcons.x, '关闭窗口', onClose, close: true),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery(
                data: media.copyWith(
                  size: Size(
                    media.size.width,
                    (media.size.height - height).clamp(0.0, double.infinity),
                  ),
                ),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
