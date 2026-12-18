import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Only the transparent icon and label strip is sampled. The chat list and
/// frosted background stay live and never enter the texture.
class TabRefraction extends StatefulWidget {
  const TabRefraction({
    super.key,
    required this.child,
    required this.lens,
    required this.lift,
    required this.selected,
    required this.enabled,
  });
  final Widget child;
  final Rect lens;
  final double lift;
  final int selected;
  final bool enabled;

  @override
  State<TabRefraction> createState() => _TabRefractionState();
}

class _TabRefractionState extends State<TabRefraction> {
  final controller = SnapshotController();
  final painter = _TabPainter();
  bool loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    painter.surface = context.ui.canvas;
    controller.clear();
  }

  Future<void> _load() async {
    if (loading || painter.shader != null) return;
    loading = true;
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/tab_lens.frag',
      );
      if (mounted) {
        setState(() {
          painter.shader = program.fragmentShader();
          _sync();
        });
      }
    } on Exception {
      // The border and raised glass still work on unsupported renderers.
    }
  }

  void _sync() {
    controller.allowSnapshotting =
        widget.enabled && widget.lift > 0 && painter.shader != null;
    painter.update(widget.lens, widget.lift);
  }

  @override
  void didUpdateWidget(TabRefraction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) _load();
    _sync();
    if (controller.allowSnapshotting && oldWidget.selected != widget.selected) {
      controller.clear();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SnapshotWidget(
    controller: controller,
    painter: painter,
    autoresize: true,
    child: widget.child,
  );
}

class _TabPainter extends SnapshotPainter {
  ui.FragmentShader? shader;
  late Color surface;
  Rect lens = Rect.zero;
  double lift = 0;

  void update(Rect rect, double amount) {
    if (lens == rect && lift == amount) return;
    lens = rect;
    lift = amount;
    notifyListeners();
  }

  @override
  bool shouldRepaint(_TabPainter oldPainter) => oldPainter != this;

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) => painter(context, offset);

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final effect = shader!
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, lens.center.dx)
      ..setFloat(3, lens.width)
      ..setFloat(4, lens.height)
      ..setFloat(5, lift)
      ..setFloat(6, surface.r)
      ..setFloat(7, surface.g)
      ..setFloat(8, surface.b)
      ..setImageSampler(0, image, filterQuality: FilterQuality.low);
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawRect(Offset.zero & size, Paint()..shader = effect)
      ..restore();
  }

  @override
  void dispose() {
    shader?.dispose();
    super.dispose();
  }
}
