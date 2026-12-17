import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A reversed chat list contains variable-height text, pictures and videos.
/// Seek using the laid-out rows, then align the actual row once it exists.
class MessageScroll {
  final controller = ScrollController(keepScrollOffset: false);
  final rows = GlobalKey();

  Iterable<int> intersecting(Rect area) sync* {
    final list = rows.currentContext?.findRenderObject();
    if (list is! RenderSliverList || !list.attached) return;
    for (
      var child = list.firstChild;
      child != null;
      child = list.childAfter(child)
    ) {
      final bounds = child.localToGlobal(Offset.zero) & child.size;
      if (bounds.overlaps(area)) yield list.indexOf(child);
    }
  }

  Future<bool> reveal(
    int Function() target, {
    required Duration duration,
  }) async {
    double low = 0;
    double? high;
    for (var pass = 0; pass < 24; pass++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!controller.hasClients) return false;
      final list = rows.currentContext?.findRenderObject();
      if (list is! RenderSliverList || list.firstChild == null) return false;
      final position = controller.position;
      final index = target();
      if (index < 0) return false;
      final first = list.firstChild!;
      final last = list.lastChild!;
      final start = list.indexOf(first);
      final end = list.indexOf(last);
      if (index >= start && index <= end) {
        var child = first;
        while (list.indexOf(child) < index) {
          child = list.childAfter(child)!;
        }
        await position.ensureVisible(
          child,
          alignment: .5,
          curve: Curves.easeOutCubic,
          duration: duration,
        );
        return controller.hasClients && target() == index && child.attached;
      }
      final from = list.childScrollOffset(first)!;
      final to = list.childScrollOffset(last)! + last.size.height;
      final mean = (to - from) / (end - start + 1);
      if (index > end) {
        low = position.pixels;
      } else {
        high = position.pixels;
      }
      final max = position.maxScrollExtent;
      var offset =
          from + (index - start + .5) * mean - position.viewportDimension / 2;
      if (high != null && (offset <= low || offset >= high)) {
        offset = (low + high) / 2;
      }
      final next = offset.clamp(0.0, max);
      if ((next - position.pixels).abs() < .1) return false;
      controller.jumpTo(next);
    }
    return false;
  }
}
