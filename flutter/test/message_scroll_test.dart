import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/ui/message_scroll.dart';

void main() {
  testWidgets(
    'distant focus stays centered after late image layout and two-sided inserts',
    (tester) async {
      final key = GlobalKey<MessageListState>();
      final controller = ScrollController(keepScrollOffset: false);
      addTearDown(controller.dispose);
      final height = ValueNotifier(64.0);
      addTearDown(height.dispose);
      final built = <int>{};
      const target = 3456;
      Widget list(int oldest, int count) => MaterialApp(
        home: MessageList(
          key: key,
          controller: controller,
          count: count,
          anchorIndex: target - oldest,
          older: null,
          newer: null,
          itemBuilder: (_, i) {
            final seq = oldest + i;
            built.add(seq);
            if (seq == target) {
              return ValueListenableBuilder<double>(
                valueListenable: height,
                builder: (_, h, _) => SizedBox(key: ValueKey(seq), height: h),
              );
            }
            return SizedBox(key: ValueKey(seq), height: seq.isEven ? 43 : 205);
          },
        ),
      );
      double y(int seq) => tester.getCenter(find.byKey(ValueKey(seq))).dy;
      await tester.pumpWidget(list(31, 100000));
      await tester.pumpAndSettle();
      expect(y(target), closeTo(300, .5));
      expect(y(target - 1), lessThan(y(target)));
      expect(y(target + 1), greaterThan(y(target)));
      expect(built.length, lessThan(32));
      height.value = 247;
      await tester.pumpAndSettle();
      expect(y(target), closeTo(300, .5));
      await tester.pumpWidget(list(1, 100060));
      await tester.pumpAndSettle();
      expect(y(target), closeTo(300, .5));
      final area = Rect.fromLTRB(0, y(target - 1), 800, y(target + 1));
      expect(
        key.currentState!.intersecting(area),
        unorderedEquals([target - 2, target - 1, target]),
      );
      controller.jumpTo(-180);
      await tester.pumpAndSettle();
      final reading = y(target + 1);
      height.value = 85;
      await tester.pumpAndSettle();
      expect(y(target + 1), closeTo(reading, .5));
    },
  );
}
