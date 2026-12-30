import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// Match TrColumn's row spacing without building off-screen rows.
class SpacedSliverList extends SliverList {
  SpacedSliverList({
    super.key,
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
  }) : super.separated(
         itemCount: itemCount,
         itemBuilder: itemBuilder,
         separatorBuilder: (context, _) =>
             SizedBox(height: context.trAdaptive.space(12)),
       );
}
