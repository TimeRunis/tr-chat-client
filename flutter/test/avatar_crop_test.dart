import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/image_upload.dart';
import 'package:tr_chat/ui/avatar_crop_page.dart';

void main() {
  final source = File('tool/media/flutter_assets/preview/elephant-660-480.jpg');
  for (final group in [true, false]) {
    testWidgets(
      'crop group=$group pans, zooms and exports only the chosen square',
      (tester) async {
        final image = (await tester.runAsync(() => decodeAvatar(source)))!;
        addTearDown(image.dispose);
        final key = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: key, home: const Scaffold()),
        );
        final result = key.currentState!.push<Rect>(
          MaterialPageRoute(
            builder: (_) => AvatarCropPage(image, group: group),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(group ? '裁切群头像' : '裁切头像'), findsOneWidget);
        await tester.tap(find.byType(Slider));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Slider>(find.byType(Slider)).value,
          greaterThan(1),
        );
        await tester.tap(find.text('重置'));
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(find.byType(Slider)).value, 1);
        await tester.dragFrom(const Offset(400, 300), const Offset(-250, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        final region = (await result)!;
        expect(region.right, image.width);
        expect(region.width, image.height);
        expect(region.height, region.width);
        final bytes = (await tester.runAsync(
          () => encodeAvatar(image, region),
        ))!;
        final output = img.decodeWebP(bytes)!;
        expect(output.width, region.width);
        expect(output.height, region.height);
        expect(output.numFrames, 1);
      },
    );
  }
}
