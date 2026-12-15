import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// All coordinates are in decoded image pixels, independent of display size.
class AvatarCropPage extends StatefulWidget {
  const AvatarCropPage(this.image, {super.key, required this.group});
  final ui.Image image;
  final bool group;

  @override
  State<AvatarCropPage> createState() => _AvatarCropPageState();
}

class _AvatarCropPageState extends State<AvatarCropPage> {
  double get width => widget.image.width.toDouble();
  double get height => widget.image.height.toDouble();
  double get shortest => math.min(width, height);
  late Offset center = Offset(width / 2, height / 2);
  double zoom = 1;
  late double startZoom;
  late Offset anchor;
  Rect get region => Rect.fromCenter(
    center: center,
    width: shortest / zoom,
    height: shortest / zoom,
  );

  void move(double scale, Offset next) {
    final edge = shortest / (2 * scale);
    setState(() {
      zoom = scale;
      center = Offset(
        next.dx.clamp(edge, width - edge),
        next.dy.clamp(edge, height - edge),
      );
    });
  }

  void reset() => move(1, Offset(width / 2, height / 2));

  Widget frame(BuildContext context, BoxConstraints box) {
    final side = math.min(480.0, box.biggest.shortestSide);
    if (side <= 0) return const SizedBox.shrink();
    Offset relative(Offset point) => point / side - const Offset(.5, .5);
    return Center(
      child: SizedBox.square(
        dimension: side,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: reset,
          onScaleStart: (d) {
            startZoom = zoom;
            anchor = center + relative(d.localFocalPoint) * region.width;
          },
          onScaleUpdate: (d) {
            final scale = (startZoom * d.scale).clamp(1.0, 6.0);
            move(
              scale,
              anchor - relative(d.localFocalPoint) * (shortest / scale),
            );
          },
          child: CustomPaint(
            painter: _CropPainter(widget.image, region, widget.group),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.group ? '裁切群头像' : '裁切头像', style: context.ui.title),
      actions: [
        TextButton(onPressed: reset, child: const Text('重置')),
        TextButton(
          onPressed: () => Navigator.pop(context, region),
          child: const Text('完成'),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        children: [
          Expanded(child: LayoutBuilder(builder: frame)),
          const SizedBox(height: 12),
          Text('拖动调整位置，双指或滑块缩放', style: context.ui.caption),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Row(
              children: [
                const Icon(LucideIcons.zoomOut, size: 18),
                Expanded(
                  child: Slider(
                    value: zoom,
                    min: 1,
                    max: 6,
                    semanticFormatterCallback: (z) =>
                        '${z.toStringAsFixed(1)} 倍',
                    onChanged: (value) => move(value, center),
                  ),
                ),
                const Icon(LucideIcons.zoomIn, size: 18),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _CropPainter extends CustomPainter {
  const _CropPainter(this.image, this.region, this.group);
  final ui.Image image;
  final Rect region;
  final bool group;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final mask = RRect.fromRectAndRadius(
      box,
      Radius.circular(size.width * (group ? .34 : .5)),
    );
    canvas.drawImageRect(
      image,
      region,
      box,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(box)
        ..addRRect(mask),
      Paint()..color = Colors.black54,
    );
    canvas.drawRRect(
      mask.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      region != old.region || image != old.image || group != old.group;
}
