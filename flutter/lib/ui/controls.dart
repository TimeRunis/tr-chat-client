import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// App brand tile. The framework covers the generic controls (avatar, tool
/// button, busy, empty view, error line, tabs, panel dialog) via
/// `package:tr_flutter_ui/tr_flutter_ui.dart`.
class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 52});
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: context.ui.ink,
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: Icon(
      LucideIcons.messagesSquare,
      color: context.ui.canvas,
      size: size * .59,
    ),
  );
}
