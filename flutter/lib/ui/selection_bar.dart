import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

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
    child: Row(
      children: [
        Expanded(
          child: TrText(
            '已选 $count 条',
            style: context.ui.caption,
            autoContrast: false,
          ),
        ),
        if (busy)
          const TrBusy()
        else ...[
          TrButton(
            '取消',
            onPressed: cancel,
            style: TrButtonStyle.ghost,
            compact: true,
          ),
          TrButton(
            '转发',
            onPressed: forward,
            style: TrButtonStyle.ghost,
            compact: true,
          ),
          TrButton(
            '撤回',
            onPressed: recall,
            style: TrButtonStyle.ghost,
            foregroundColor: context.ui.danger,
            compact: true,
          ),
        ],
      ],
    ),
  );
}
