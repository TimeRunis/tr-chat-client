import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A persistent thumb with its own gutter so dragging never selects a tile.
class FastScrollView extends StatefulWidget {
  const FastScrollView({super.key, required this.slivers});
  final List<Widget> slivers;

  @override
  State<FastScrollView> createState() => _FastScrollViewState();
}

class _FastScrollViewState extends State<FastScrollView> {
  final controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: RawScrollbar(
      controller: controller,
      interactive: true,
      thumbVisibility: true,
      trackVisibility: true,
      thumbColor: context.ui.muted,
      trackColor: context.ui.soft,
      radius: const Radius.circular(8),
      trackRadius: const Radius.circular(8),
      thickness: 10,
      minThumbLength: 48,
      mainAxisMargin: 6,
      crossAxisMargin: 4,
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 15),
        child: CustomScrollView(
          controller: controller,
          slivers: widget.slivers,
        ),
      ),
    ),
  );
}
