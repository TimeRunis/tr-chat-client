import 'package:material_ui/material_ui.dart';

import 'theme.dart';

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
                    Icon(Icons.alternate_email_rounded, color: color, size: 18),
                  const SizedBox(width: 5),
                  Text(
                    count == 1 ? '有人@我' : '$count 条@我',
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
              message: '关闭提醒',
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
