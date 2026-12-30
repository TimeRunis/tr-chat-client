import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/ui/reply.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

void main() {
  testWidgets('outgoing row stays inside both clipped viewport edges', (
    tester,
  ) async {
    const viewportKey = ValueKey('chat-viewport');
    const contentKey = ValueKey('message-content');
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: viewportKey,
              width: 300,
              height: 80,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SwipeReply(
                  onReply: () {},
                  child: ColoredBox(
                    key: contentKey,
                    color: const Color(0xff0088cc),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(contentKey)),
    );
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();

    final content = tester.getRect(find.byKey(contentKey));
    final viewport = tester.getRect(find.byKey(viewportKey));
    expect(content.right, lessThanOrEqualTo(viewport.right + .1));
    await gesture.up();
    await tester.pumpAndSettle();

    final reverse = await tester.startGesture(
      tester.getCenter(find.byKey(contentKey)),
    );
    await reverse.moveBy(const Offset(-140, 0));
    await tester.pump();
    expect(
      tester.getRect(find.byKey(contentKey)).left,
      greaterThanOrEqualTo(viewport.left - .1),
    );
    await reverse.up();
    await tester.pumpAndSettle();
  });

  testWidgets('incoming row stays inside both clipped viewport edges', (
    tester,
  ) async {
    const viewportKey = ValueKey('chat-viewport');
    const contentKey = ValueKey('message-content');
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: viewportKey,
              width: 300,
              height: 80,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SwipeReply(
                  onReply: () {},
                  child: ColoredBox(
                    key: contentKey,
                    color: const Color(0xff0088cc),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(contentKey)),
    );
    await gesture.moveBy(const Offset(-140, 0));
    await tester.pump();

    final content = tester.getRect(find.byKey(contentKey));
    final viewport = tester.getRect(find.byKey(viewportKey));
    expect(content.left, greaterThanOrEqualTo(viewport.left - .1));
    await gesture.up();
    await tester.pumpAndSettle();

    final reverse = await tester.startGesture(
      tester.getCenter(find.byKey(contentKey)),
    );
    await reverse.moveBy(const Offset(140, 0));
    await tester.pump();
    expect(
      tester.getRect(find.byKey(contentKey)).right,
      lessThanOrEqualTo(viewport.right + .1),
    );
    await reverse.up();
    await tester.pumpAndSettle();
  });

  testWidgets('mouse drag updates a reply swipe', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 80,
              child: SwipeReply(
                onReply: () {},
                child: const ColoredBox(color: Color(0xff0088cc)),
              ),
            ),
          ),
        ),
      ),
    );
    final bounds = tester.getRect(find.byType(SwipeReply));
    final drag = await tester.startGesture(
      Offset(bounds.right - 8, bounds.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-80, 0));
    await tester.pump();
    final transform = tester.widget<Transform>(
      find.byKey(const ValueKey('swipe-reply-translation')),
    );
    expect(transform.transform.getTranslation().x, lessThan(-1));
    await drag.up();
    await tester.pumpAndSettle();
  });
}
