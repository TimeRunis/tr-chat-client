import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'theme.dart';

class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.count,
    required this.busy,
    required this.cancel,
    this.forward,
    this.recall,
  });
  final int count;
  final bool busy;
  final VoidCallback cancel;
  final VoidCallback? forward, recall;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(left: 16, right: 6),
    decoration: BoxDecoration(
      color: context.ui.soft,
      border: Border.all(color: context.ui.line),
      borderRadius: BorderRadius.circular(22),
    ),
    child: TextButtonTheme(
      data: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
      child: Row(
        children: [
          Expanded(child: Text('已选 $count 条', style: context.ui.caption)),
          if (busy)
            const Busy()
          else ...[
            TextButton(onPressed: cancel, child: const Text('取消')),
            TextButton(onPressed: forward, child: const Text('转发')),
            TextButton(
              onPressed: recall,
              style: TextButton.styleFrom(foregroundColor: context.ui.danger),
              child: const Text('撤回'),
            ),
          ],
        ],
      ),
    ),
  );
}
