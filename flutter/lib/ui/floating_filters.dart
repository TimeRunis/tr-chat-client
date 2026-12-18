import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'motion.dart';
import 'tab_refraction.dart';

class FilterTab {
  const FilterTab(this.label, this.icon, {this.badge = 0});
  final String label;
  final IconData icon;
  final int badge;
}

class FloatingFilters extends StatefulWidget {
  const FloatingFilters(
    this.tabs,
    this.index,
    this.select, {
    super.key,
    required this.glass,
    required this.pageBuilder,
  });
  final List<FilterTab> tabs;
  final int index;
  final ValueChanged<int> select;
  final bool glass;
  final IndexedWidgetBuilder pageBuilder;

  @override
  State<FloatingFilters> createState() => _FloatingFiltersState();
}

class _FloatingFiltersState extends State<FloatingFilters>
    with SingleTickerProviderStateMixin {
  // A single scroll position drives both the pages and the floating lens.
  // keepPage is disabled because the workspace owns the last settled tab.
  late final _pages = PageController(
    initialPage: widget.index,
    keepPage: false,
  );
  late final _lift = AnimationController(vsync: this);
  int _motionId = 0;
  int? _hovered;
  bool _dragging = false;
  Duration _duration = Duration.zero;
  bool get _reduceMotion => _duration == Duration.zero;
  double get _page => _pages.hasClients && _pages.position.hasContentDimensions
      ? (_pages.page ?? 0).clamp(0.0, widget.tabs.length - 1.0)
      : widget.index.toDouble();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _duration = context.motion;
    _lift.duration = _duration * .28;
    _lift.reverseDuration = _duration * .34;
    if (_reduceMotion) _lift.value = 0;
  }

  @override
  void dispose() {
    _pages.dispose();
    _lift.dispose();
    super.dispose();
  }

  void _begin() {
    _motionId++;
    _dragging = true;
    if (!_reduceMotion && widget.glass) _lift.forward();
  }

  void _move(double page) {
    final position = _pages.position;
    final x = page.clamp(0.0, widget.tabs.length - 1.0);
    _pages.jumpTo(x * position.viewportDimension);
  }

  Future<void> _snap(int index) async {
    final id = ++_motionId;
    _dragging = false;
    final delta = (index - _page).abs();
    if (_reduceMotion || delta < .001) {
      _pages.jumpToPage(index);
    } else {
      if (widget.glass) _lift.forward();
      await _pages.animateToPage(
        index,
        duration: _duration * delta.clamp(.35, 1.0),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted || id != _motionId) return;
    _lift.reverse();
    if (index != widget.index) widget.select(index);
  }

  void _release({double velocity = 0, bool cancel = false}) {
    if (!_dragging) return;
    final x = _page;
    final next = velocity.abs() < 400
        ? x.round()
        : velocity < 0
        ? x.ceil()
        : x.floor();
    _snap(cancel ? widget.index : next);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => _begin(),
        onHorizontalDragUpdate: (d) =>
            _move(_page - d.delta.dx / _pages.position.viewportDimension),
        onHorizontalDragEnd: (d) => _release(velocity: d.primaryVelocity ?? 0),
        onHorizontalDragCancel: () => _release(cancel: true),
        child: PageView.builder(
          controller: _pages,
          physics: const NeverScrollableScrollPhysics(),
          pageSnapping: false,
          itemCount: widget.tabs.length,
          itemBuilder: widget.pageBuilder,
        ),
      ),
      Align(alignment: Alignment.bottomCenter, child: _bar(context)),
    ],
  );

  Widget _bar(BuildContext context) {
    final ui = context.ui;
    final primary = Theme.of(context).colorScheme.primary;
    final accent = primary != ui.ink
        ? primary
        : (ui.dark ? const Color(0xff4aa6ff) : const Color(0xff007aff));
    final count = widget.tabs.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 14),
      constraints: const BoxConstraints(maxWidth: 410),
      height: 66,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          _BarSurface(glass: widget.glass),
          Padding(
            padding: const EdgeInsets.all(5),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth / count;
                void drag(Offset point) {
                  if (!_dragging) _begin();
                  _move(point.dx / width - .5);
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (details) =>
                      drag(details.localPosition),
                  onHorizontalDragUpdate: (details) =>
                      drag(details.localPosition),
                  onHorizontalDragEnd: (_) => _release(),
                  onHorizontalDragCancel: () => _release(cancel: true),
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_pages, _lift]),
                    builder: (context, _) {
                      final x = _page;
                      final lift = widget.glass && !_reduceMotion
                          ? (_lift.status == AnimationStatus.reverse
                                ? Curves.easeIn.transform(_lift.value)
                                : Curves.easeOut.transform(_lift.value))
                          : 0.0;
                      final stretch = (x - x.round()).abs() * width * .94;
                      final lens = Rect.fromCenter(
                        center: Offset(
                          (x + .5) * width,
                          constraints.maxHeight / 2,
                        ),
                        width: width + (width * .24 + stretch) * lift,
                        height: constraints.maxHeight + 20 * lift,
                      );
                      return Stack(
                        clipBehavior: Clip.none,
                        fit: StackFit.expand,
                        children: [
                          // Keep mouse hover out of the frozen tab texture.
                          if (_hovered case final i?
                              when lift == 0 && i != x.round())
                            Positioned(
                              left: i * width,
                              width: width,
                              top: 0,
                              bottom: 0,
                              child: DecoratedBox(
                                decoration: ShapeDecoration(
                                  shape: const StadiumBorder(),
                                  color: Theme.of(context).hoverColor,
                                ),
                              ),
                            ),
                          Positioned.fromRect(
                            rect: lens,
                            child: _SelectionLens(lift),
                          ),
                          TabRefraction(
                            enabled: widget.glass && !_reduceMotion,
                            lift: lift,
                            lens: lens,
                            selected: x.round(),
                            child: Row(
                              children: [
                                for (final (i, tab) in widget.tabs.indexed)
                                  Expanded(
                                    child: Semantics(
                                      button: true,
                                      selected: i == x.round(),
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          customBorder: const StadiumBorder(),
                                          hoverColor: Colors.transparent,
                                          onHover: (active) {
                                            if (active || _hovered == i) {
                                              setState(
                                                () => _hovered = active
                                                    ? i
                                                    : null,
                                              );
                                            }
                                          },
                                          highlightColor: Colors.transparent,
                                          splashFactory: NoSplash.splashFactory,
                                          onTap: () => _snap(i),
                                          child: _TabContent(
                                            tab,
                                            i == x.round() ? accent : ui.ink,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TabContent extends StatelessWidget {
  const _TabContent(this.tab, this.color);
  final FilterTab tab;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Badge.count(
              count: tab.badge,
              isLabelVisible: tab.badge > 0,
              maxCount: 99,
              backgroundColor: context.accent == context.ui.ink
                  ? const Color(0xffff3b30)
                  : context.accent,
              textColor: context.accent == context.ui.ink
                  ? Colors.white
                  : Theme.of(context).colorScheme.onPrimary,
              offset: const Offset(5, -3),
              child: Icon(tab.icon, size: 26, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              tab.label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                height: 1.12,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarSurface extends StatelessWidget {
  const _BarSurface({required this.glass});
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final radius = BorderRadius.circular(48);
    final fill =
        ui.background ?? (ui.dark ? const Color(0xff333337) : Colors.white);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: glass ? null : ui.canvas,
        border: Border.all(
          color: glass
              ? Colors.white.withValues(alpha: ui.dark ? .2 : .96)
              : ui.line,
        ),
        gradient: glass
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  fill.withValues(alpha: ui.dark ? .85 : .98),
                  fill.withValues(alpha: ui.dark ? .68 : .88),
                  fill.withValues(alpha: ui.dark ? .8 : .96),
                ],
              )
            : null,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: ui.dark ? .32 : .10),
            blurRadius: 28,
            spreadRadius: -3,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: glass
          ? ClipRRect(
              borderRadius: radius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: surface,
              ),
            )
          : surface,
    );
  }
}

class _SelectionLens extends StatelessWidget {
  const _SelectionLens(this.lift);
  final double lift;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final rest = ui.ink.withValues(alpha: ui.dark ? .15 : .075);
    final tint = ui.dark ? ui.selected : ui.canvas;
    final body = Color.lerp(rest, tint.withValues(alpha: .94), lift)!;
    final highlight = Colors.white.withValues(alpha: ui.dark ? .34 : .9);
    final shade = Color.alphaBlend(
      Colors.black.withValues(alpha: (ui.dark ? .23 : .11) * lift),
      body,
    );
    return DecoratedBox(
      key: lift == 0 ? null : const ValueKey('liquid-lens'),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        shadows: lift == 0
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .13 * lift),
                  blurRadius: 24,
                  spreadRadius: -2,
                  offset: const Offset(0, 4),
                ),
              ],
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(rest, highlight, lift)!,
            shade,
            body,
            body,
            Color.lerp(body, shade, .8)!,
            Color.lerp(rest, highlight, lift)!,
          ],
          stops: const [0, .06, .31, .78, .94, 1],
        ),
      ),
      child: lift == 0 ? null : CustomPaint(painter: _GlassRim(lift, ui.dark)),
    );
  }
}

class _GlassRim extends CustomPainter {
  const _GlassRim(this.lift, this.dark);
  final double lift;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = (Offset.zero & size).deflate(.8);
    final outline = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(size.height / 2),
    );
    final edge = SweepGradient(
      colors:
          [
                Colors.white,
                const Color(0xffa4e6f0),
                Colors.white,
                const Color(0xffcdbeff),
                Colors.white,
                Colors.white70,
                Colors.white24,
                const Color(0xfffbf1b8),
                Colors.white,
              ]
              .map(
                (color) => color.withValues(
                  alpha: color.a * lift * (dark ? .55 : .95),
                ),
              )
              .toList(),
      stops: const [0, .08, .16, .35, .41, .55, .77, .85, 1],
    );
    canvas.drawRRect(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = edge.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_GlassRim old) => old.lift != lift || old.dark != dark;
}
