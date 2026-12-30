import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

class MentionButton extends StatelessWidget {
  const MentionButton({
    super.key,
    required this.count,
    required this.jump,
    required this.close,
    required this.loading,
  });
  final int count;
  final VoidCallback? jump;
  final VoidCallback close;
  final bool loading;

  @override
  Widget build(BuildContext context) => _ReminderButton(
    icon: Icons.alternate_email_rounded,
    label: count == 1 ? '有人@我' : '$count 条@我',
    count: count,
    loading: loading,
    jump: jump,
    close: close,
    closeLabel: '关闭提醒',
  );
}

class UnreadButton extends StatelessWidget {
  const UnreadButton({
    super.key,
    required this.count,
    required this.jump,
    required this.close,
    required this.loading,
  });
  final int count;
  final VoidCallback? jump;
  final VoidCallback close;
  final bool loading;

  @override
  Widget build(BuildContext context) => _ReminderButton(
    icon: LucideIcons.messageCircle,
    label: '$count 条未读',
    count: count,
    loading: loading,
    jump: jump,
    close: close,
    closeLabel: '关闭未读跳转',
  );
}

class _ReminderButton extends StatelessWidget {
  const _ReminderButton({
    required this.icon,
    required this.label,
    required this.count,
    required this.jump,
    required this.close,
    required this.closeLabel,
    required this.loading,
  });
  final IconData icon;
  final String label, closeLabel;
  final int count;
  final VoidCallback? jump;
  final VoidCallback close;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final color = context.highlight;
    return Material(
      color: ui.canvas,
      elevation: 4,
      shadowColor: Colors.black38,
      clipBehavior: Clip.antiAlias,
      shape: const StadiumBorder(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: jump,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading)
                    SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  else
                    Icon(icon, color: color, size: 18),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: color,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: close,
            child: Tooltip(
              message: closeLabel,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 12, 11, 12),
                child: Icon(Icons.close_rounded, size: 16, color: ui.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
