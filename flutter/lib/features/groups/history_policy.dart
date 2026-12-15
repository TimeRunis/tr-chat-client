import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../domain/models.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';

class HistorySetting extends StatelessWidget {
  const HistorySetting(this.policy, this.change, {super.key});
  final HistoryPolicy policy;
  final ValueChanged<HistoryPolicy>? change;
  @override
  Widget build(BuildContext context) => PanelAnchor(
    builder: (source) => ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: change != null,
      title: const Text('新成员可见历史', style: TextStyle(fontSize: 14)),
      subtitle: Text(switch (policy.mode) {
        'none' => '仅入群后消息',
        'last' => '最近 ${policy.count} 条',
        _ => '全部历史',
      }, style: context.ui.caption),
      trailing: const Icon(LucideIcons.chevronRight, size: 18),
      onTap: () async {
        final value = await showPanel<HistoryPolicy>(
          context: source,
          builder: (_) => _HistoryDialog(policy),
        );
        if (context.mounted && value != null && value != policy) {
          change?.call(value);
        }
      },
    ),
  );
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog(this.policy);
  final HistoryPolicy policy;
  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  static const modes = ['all', 'last', 'none'];
  late String mode = widget.policy.mode;
  late final count = TextEditingController(
    text: '${widget.policy.count ?? 100}',
  );
  @override
  void dispose() {
    count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(count.text) ?? 0;
    final valid = mode != 'last' || (n >= 1 && n <= 2147483647);
    return PanelDialog(
      '新成员可见历史',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('仅影响之后接受邀请的成员，消息和附件一起计算。', style: context.ui.caption),
          const SizedBox(height: 16),
          Tabs(
            const ['全部历史', '最近几条', '仅入群后'],
            modes.indexOf(mode),
            (i) => setState(() => mode = modes[i]),
          ),
          if (mode == 'last')
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: TextField(
                controller: count,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: '可见条数',
                  errorText: valid ? null : '请输入 1 至 2147483647',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: valid
                ? () => Navigator.pop<HistoryPolicy>(context, (
                    mode: mode,
                    count: mode == 'last' ? n : null,
                  ))
                : null,
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}
