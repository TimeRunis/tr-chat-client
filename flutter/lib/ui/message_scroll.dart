import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

typedef LocateMessage = void Function(BuildContext source, String id, int seq);

/// Children are numbered oldest to newest. The target is the first child of
/// the upward-growing sliver. The other sliver grows downwards independently,
/// so inserting a newer page never shifts the message being read.
class MessageList extends StatefulWidget {
  const MessageList({
    required super.key,
    required this.controller,
    required this.count,
    required this.anchorIndex,
    this.bottomInset = 0,
    required this.itemBuilder,
    required this.older,
    required this.newer,
  });

  final ScrollController controller;
  final int count;
  final int? anchorIndex;
  final double bottomInset;
  final IndexedWidgetBuilder itemBuilder;
  final Widget? older, newer;

  @override
  State<MessageList> createState() => MessageListState();
}

class MessageListState extends State<MessageList> {
  final _before = GlobalKey();
  final _after = GlobalKey();
  final _target = GlobalKey();
  double _height = 0;
  int get _split => widget.anchorIndex ?? widget.count - 1;

  Iterable<int> intersecting(Rect area) sync* {
    for (final key in [_before, _after]) {
      final list = key.currentContext?.findRenderObject();
      if (list is! RenderSliverList || !list.attached) continue;
      for (
        var child = list.firstChild;
        child != null;
        child = list.childAfter(child)
      ) {
        final bounds = child.localToGlobal(Offset.zero) & child.size;
        if (!bounds.overlaps(area)) continue;
        final i = list.indexOf(child);
        yield key == _before ? _split - i : _split + i + 1;
      }
    }
  }

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients) return;
      final box = _target.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final p = widget.controller.position;
      // Follow late image layout until the user starts scrolling.
      if (p.pixels.abs() > .5 || p.isScrollingNotifier.value) return;
      if (_height != box.size.height) setState(() => _height = box.size.height);
    });
  }

  Widget _buildOlder(BuildContext context, int i) {
    final row = widget.itemBuilder(context, _split - i);
    if (widget.anchorIndex == null || i != 0) return row;
    _measure();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measure();
        return false;
      },
      child: SizeChangedLayoutNotifier(key: _target, child: row),
    );
  }

  @override
  Widget build(BuildContext context) {
    final anchored = widget.anchorIndex != null;
    return LayoutBuilder(
      builder: (context, bounds) {
        // The centre of a reversed viewport is the target's bottom edge.
        final anchor = !anchored || bounds.maxHeight <= 0
            ? 0.0
            : (.5 - _height / (2 * bounds.maxHeight)).clamp(0.0, .5);
        return CustomScrollView(
          controller: widget.controller,
          reverse: true,
          center: anchored ? _before : null,
          anchor: anchor,
          physics: anchored ? const AlwaysScrollableScrollPhysics() : null,
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(height: 20 + widget.bottomInset),
            ),
            if (widget.newer case final more?) SliverToBoxAdapter(child: more),
            if (anchored)
              SliverList.builder(
                key: _after,
                itemCount: widget.count - _split - 1,
                itemBuilder: (context, i) =>
                    widget.itemBuilder(context, _split + i + 1),
              ),
            SliverList.builder(
              key: _before,
              itemCount: _split + 1,
              itemBuilder: _buildOlder,
            ),
            if (widget.older case final more?) SliverToBoxAdapter(child: more),
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
          ],
        );
      },
    );
  }
}
