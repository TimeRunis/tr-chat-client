import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Reused in the library and in the conversation file browser.
class MediaTile extends StatelessWidget {
  const MediaTile({
    super.key,
    required this.preview,
    required this.video,
    required this.onTap,
    this.onLongPress,
    this.order,
    this.seconds,
    this.label,
  });
  final Widget preview;
  final bool video;
  final int? order, seconds;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final selected = (order ?? 0) > 0;
    return Semantics(
      button: true,
      selected: selected,
      label: label ?? (video ? '视频' : '图片'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: ColoredBox(
          color: context.ui.soft,
          child: Stack(
            fit: StackFit.expand,
            children: [
              preview,
              if (selected) const ColoredBox(color: Colors.black38),
              if (order == null && video)
                const Center(
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.black54,
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
              if (order != null) ...[
                Positioned(
                  top: 7,
                  right: 7,
                  child: Container(
                    alignment: Alignment.center,
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xff202020)
                          : Colors.black26,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.6),
                    ),
                    child: selected
                        ? Text(
                            '$order',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : null,
                  ),
                ),
                if (video)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black54],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(7, 14, 8, 6),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            const Spacer(),
                            if (seconds case final int s)
                              Text(
                                '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap, onLongPress: onLongPress),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MediaGrid extends StatelessWidget {
  const MediaGrid({
    super.key,
    required this.count,
    required this.builder,
    this.padding = const EdgeInsets.all(10),
  });
  final int count;
  final IndexedWidgetBuilder builder;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: padding,
    sliver: SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 148,
        mainAxisSpacing: 5,
        crossAxisSpacing: 5,
      ),
      itemCount: count,
      itemBuilder: builder,
    ),
  );
}
