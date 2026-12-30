import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// The native tool window owns hit testing and paints the hover background
/// behind this transparent content. Keep the hit areas in tray_panel.h in sync.
class TrayMenu extends StatelessWidget {
  const TrayMenu({
    super.key,
    required this.cards,
    required this.count,
    required this.flashing,
  });
  static const rowHeight = 72.0;
  static Size size(int rows) => Size(320, 50 + rows * rowHeight + 54);
  final List<Widget> cards;
  final int count;
  final bool flashing;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    Widget line(
      String left,
      String right,
      Color color, {
      bool header = false,
    }) => SizedBox(
      height: header ? 50 : 54,
      child: Padding(
        padding: const EdgeInsets.only(left: 18, right: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                left,
                style: TextStyle(
                  color: ui.ink,
                  fontSize: header ? 15 : 14,
                  fontWeight: header ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            SizedBox(
              width: 90,
              child: Center(
                child: Text(
                  right,
                  style: TextStyle(color: color, fontSize: header ? 13 : 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        line(
          '未读会话   $count',
          '忽略全部',
          flashing ? context.accent : ui.muted,
          header: true,
        ),
        Expanded(
          child: cards.isEmpty
              ? Center(
                  child: Text(
                    '暂无未读消息',
                    style: ui.caption.copyWith(fontSize: 14),
                  ),
                )
              : Column(
                  children: [
                    for (final card in cards)
                      SizedBox(
                        height: rowHeight,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8, right: 12),
                          child: card,
                        ),
                      ),
                  ],
                ),
        ),
        line('打开 TR Chat', '退出', ui.danger),
      ],
    );
  }
}

// The main Flutter window may be hidden and no longer receive frames. Paint a
// one-shot widget tree without showing the chat or moving its keyboard focus.
Future<Uint8List> trayPixels({
  required ui.FlutterView view,
  required ThemeData theme,
  required Size size,
  required double scale,
  required Widget child,
}) async {
  final boundary = RenderRepaintBoundary();
  final pipeline = PipelineOwner();
  final root = RenderView(
    view: view,
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.tight(size),
      physicalConstraints: BoxConstraints.tight(size * scale),
      devicePixelRatio: scale,
    ),
    child: boundary,
  );
  pipeline.rootNode = root;
  root.prepareInitialFrame();
  final owner = BuildOwner(focusManager: FocusManager());
  final element = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: MediaQuery(
      data: MediaQueryData(size: size, devicePixelRatio: scale),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Theme(
          data: theme,
          child: DefaultTextStyle(
            style: theme.textTheme.bodyMedium!,
            child: child,
          ),
        ),
      ),
    ),
  ).attachToRenderTree(owner);
  try {
    owner.buildScope(element);
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final image = await boundary.toImage(pixelRatio: scale);
    try {
      final bytes = await image.toByteData();
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    RenderObjectToWidgetAdapter<RenderBox>(container: boundary)
        .attachToRenderTree(owner, element);
    owner.buildScope(element);
    owner.finalizeTree();
    owner.focusManager.dispose();
    pipeline.rootNode = null;
    root.dispose();
    boundary.dispose();
    pipeline.dispose();
  }
}
