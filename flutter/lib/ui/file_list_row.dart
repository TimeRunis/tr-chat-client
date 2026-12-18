import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class FileListRow extends StatelessWidget {
  const FileListRow({
    super.key,
    required this.name,
    required this.subtitle,
    required this.trailing,
    this.preview,
    this.video = false,
    this.onTap,
  });
  final String name;
  final Widget subtitle, trailing;
  final Widget? preview;
  final bool video;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    leading: Container(
      width: 52,
      height: 52,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.ui.soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: preview == null
          ? const Icon(LucideIcons.file)
          : Stack(
              fit: StackFit.expand,
              children: [
                preview!,
                if (video)
                  const ColoredBox(
                    color: Colors.black38,
                    child: Icon(Icons.play_arrow_rounded, color: Colors.white),
                  ),
              ],
            ),
    ),
    title: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
    subtitle: subtitle,
    trailing: trailing,
  );
}
