import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'motion.dart';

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
                      final stretch = (x - x.round()).abs() * width * .26;
                      return Stack(
                        clipBehavior: Clip.none,
                        fit: StackFit.expand,
                        children: [
                          Positioned(
                            left: x * width - 6 * lift - stretch / 2,
                            width: width + 12 * lift + stretch,
                            top: -8 * lift,
                            bottom: -8 * lift,
                            child: _SelectionLens(lift),
                          ),
                          Row(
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
                                        highlightColor: Colors.transparent,
                                        onTap: () => _snap(i),
                                        child: Transform.scale(
                                          scale: i == x.round()
                                              ? 1 + .08 * lift
                                              : 1,
                                          child: _TabContent(
                                            tab,
                                            i == x.round() ? accent : ui.ink,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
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
                  fill.withValues(alpha: .84),
                  fill.withValues(alpha: .48),
                  fill.withValues(alpha: .7),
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
            color: Colors.black.withValues(alpha: ui.dark ? .32 : .12),
            blurRadius: 26,
            spreadRadius: -4,
            offset: const Offset(0, 5),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: .065),
            blurRadius: 5,
            spreadRadius: -1,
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
    return DecoratedBox(
      key: lift == 0 ? null : const ValueKey('liquid-lens'),
      decoration: ShapeDecoration(
        shape: StadiumBorder(
          side: BorderSide(
            color: Colors.white.withValues(alpha: (ui.dark ? .5 : 1) * lift),
          ),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(
              rest,
              Colors.white.withValues(alpha: ui.dark ? .32 : .94),
              lift,
            )!,
            Color.lerp(rest, ui.canvas.withValues(alpha: .38), lift)!,
            Color.lerp(
              rest,
              Colors.white.withValues(alpha: ui.dark ? .22 : .86),
              lift,
            )!,
          ],
        ),
        shadows: lift == 0
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .15 * lift),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
    );
  }
}
