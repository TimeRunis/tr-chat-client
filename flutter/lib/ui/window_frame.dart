import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

enum WindowCloseAction { ask, tray, quit }

typedef WindowCloseChoice = ({WindowCloseAction action, bool remember});

/// The window caption bar itself comes from the framework's `TrWindowFrame`;
/// this dialog only covers the app's close-behaviour choice.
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
  Widget build(BuildContext context) => TrPanelDialog(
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
