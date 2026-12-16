import 'package:material_ui/material_ui.dart';

/// A saturation/value plane and a separate hue strip. Preserve the hue even
/// when the user drags to pure white or black.
class ColorPicker extends StatelessWidget {
  const ColorPicker({super.key, required this.value, required this.onChanged});
  final HSVColor value;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [_plane(false), const SizedBox(height: 12), _plane(true)],
  );

  Widget _plane(bool hue) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = hue ? 26.0 : 148.0;
      final x = hue ? value.hue / 360 : value.saturation;
      final y = hue ? .5 : 1 - value.value;
      void update(Offset point) {
        final u = (point.dx / width).clamp(0.0, 1.0);
        final v = (point.dy / height).clamp(0.0, 1.0);
        onChanged(
          hue
              ? value.withHue(u * 360)
              : value.withSaturation(u).withValue(1 - v),
        );
      }

      Color tone(double h) => HSVColor.fromAHSV(1, h, 1, 1).toColor();
      return Semantics(
        label: hue ? '色相' : '饱和度与明度',
        child: GestureDetector(
          onTapDown: (event) => update(event.localPosition),
          onPanStart: (event) => update(event.localPosition),
          onPanUpdate: (event) => update(event.localPosition),
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: hue
                            ? [for (var i = 0; i <= 6; i++) tone(i * 60.0)]
                            : [Colors.white, tone(value.hue)],
                      ),
                    ),
                    child: hue
                        ? null
                        : const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Colors.black],
                              ),
                            ),
                          ),
                  ),
                ),
                Positioned(
                  left: x * width - 9,
                  top: y * height - 9,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: hue ? tone(value.hue) : value.toColor(),
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [
                        BoxShadow(color: Colors.black45, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
