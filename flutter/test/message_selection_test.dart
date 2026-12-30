import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/ui/message_selection.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

void main() {
  testWidgets('mouse marquee auto-scrolls when held near the top edge', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 240,
            child: SelectionMarquee(
              enabled: true,
              controller: scroll,
              reverse: true,
              onStart: () {},
              onSelect: (_) {},
              child: ListView.builder(
                controller: scroll,
                reverse: true,
                itemExtent: 60,
                itemCount: 20,
                itemBuilder: (_, index) => Text('message $index'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      const Offset(100, 30),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(const Offset(145, 30));
    await tester.pump();
    final before = scroll.offset;
    await tester.pump(const Duration(milliseconds: 320));
    expect(scroll.offset, greaterThan(before));
    await gesture.up();
    await tester.pump();
  });

  testWidgets('wheel scrolling checkpoints an active mouse selection', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var starts = 0;
    var selections = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 240,
            child: SelectionMarquee(
              enabled: true,
              controller: scroll,
              reverse: true,
              onStart: () => starts++,
              onSelect: (_) => selections++,
              child: ListView.builder(
                controller: scroll,
                reverse: true,
                itemExtent: 60,
                itemCount: 20,
                itemBuilder: (_, index) => Text('message $index'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      const Offset(100, 120),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(const Offset(145, 120));
    await tester.pump();
    final startCount = starts;
    final selectionCount = selections;
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(145, 120),
        scrollDelta: Offset(0, -80),
      ),
    );
    await tester.pump();
    expect(starts, greaterThan(startCount));
    expect(selections, greaterThan(selectionCount));
    await gesture.up();
    await tester.pump();
  });

  testWidgets('selected rows have no fill and let reply animation overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        home: const Scaffold(
          body: SelectableMessageRow(
            selecting: true,
            checked: true,
            toggle: null,
            child: SizedBox(width: 180, height: 48),
          ),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(SelectableMessageRow),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(material.color, Colors.transparent);
    expect(material.clipBehavior, Clip.none);
  });
}
