import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/account_caches.dart';
import 'package:tr_chat/data/media_library.dart';
import 'package:tr_chat/data/document_folder.dart';
import 'package:tr_chat/features/chat/document_picker.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/features/chat/media_picker.dart';
import 'package:tr_chat/features/conversations/cache_management.dart';
import 'package:tr_chat/ui/media_tile.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'support/fixtures.dart';

class _Item extends LocalMedia {
  _Item(String name) : super.desktop(File(name));
  bool? requestedOriginal;
  @override
  Future<Uint8List?> thumbnail() async => null;
  @override
  Future<PendingFile> prepare(bool original) async {
    requestedOriginal = original;
    return PendingFile(id, id, 100, 'upload-$id');
  }
}

class _Library extends MediaLibrary {
  final photo = _Item('a.jpg');
  final video = _Item('b.mp4');
  @override
  bool get desktop => false;
  @override
  Future<List<MediaAlbum>> albums() async => [
    MediaAlbum(
      '最近项目',
      (page, size) async => [photo, video],
      count: () async => 2,
    ),
  ];
}

class _LargeLibrary extends MediaLibrary {
  final pages = <int>[];
  @override
  bool get desktop => false;
  @override
  Future<List<MediaAlbum>> albums() async => [
    MediaAlbum('相册', (page, size) async {
      pages.add(page);
      return List.generate(size, (i) => _Item('${page * size + i}.jpg'));
    }, count: () async => 6000),
  ];
}

class _Cache extends Fake implements AttachmentCache {
  final sizes = {
    CacheKind.messages: 1024,
    CacheKind.image: 2048,
    CacheKind.video: 4096,
  };
  @override
  Future<Map<CacheKind, int>> usage() async => {...sizes};
  @override
  Future<void> clear(Set<CacheKind> kinds) async {
    for (final kind in kinds) {
      sizes.remove(kind);
    }
  }
}

class _Accounts extends Fake implements AccountCaches {
  @override
  final accounts = const [
    CachedAccount('https://one.example', '1', '林一', 'a'),
    CachedAccount('https://two.example', '2', '林夏', 'b'),
  ];
  @override
  CachedAccount get current => accounts.first;
  final removed = <(String?, Set<CacheKind>)>[];
  @override
  Future<Map<CacheKind, int>> usage(CachedAccount? scope) async => {
    CacheKind.messages: scope == null
        ? 3072
        : scope == current
        ? 1024
        : 2048,
  };
  @override
  Future<void> clear(CachedAccount? scope, Set<CacheKind> kinds) async {
    removed.add((scope?.key, {...kinds}));
  }
}

void main() {
  test(
    'Android recent media uses file dates before paging, ignoring rescan order',
    () {
      final android = MediaLibrary.recentOrder(android: true).childMap();
      expect(android['orderBy'], [
        {'column': 'date_modified', 'isAsc': false},
        {'column': 'datetaken', 'isAsc': false},
        {'column': '_id', 'isAsc': false},
      ]);
    },
    // photo_manager rejects MediaStore.dateTaken on Apple hosts.
    skip: Platform.isMacOS || Platform.isIOS,
  );

  test('iOS recent media sorts by creation date and requests titles', () {
    final ios = MediaLibrary.recentOrder(android: false).childMap();
    expect(ios['orderBy'], [
      {'column': 'creationDate', 'isAsc': false},
    ]);
    expect(ios['needTitle'], true);
  });

  Future<void> dragThumb(WidgetTester tester) async {
    final area = tester.getRect(find.byType(TrFastScrollView));
    final thumb = tester.widget<RawScrollbar>(find.byType(RawScrollbar));
    expect(thumb.controller, isNotNull);
    expect(thumb.interactive, isTrue);
    // The framework scrollbar fades out at rest; nudge the list so the thumb
    // is visible and interactive before grabbing it.
    await tester.flingFrom(area.center, const Offset(0, -140), 900);
    await tester.pump();
    final drag = await tester.startGesture(
      area.topRight + const Offset(-9, 25),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await drag.moveBy(const Offset(0, 25));
    await tester.pump();
    await drag.moveBy(Offset(0, area.height * .8));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final position = thumb.controller!.position;
    expect(position.pixels, greaterThan(position.maxScrollExtent * .7));
  }

  testWidgets(
    'one thumb drag jumps across an entire album without fetching intervening pages',
    (tester) async {
      final library = _LargeLibrary();
      await tester.pumpWidget(
        MaterialApp(home: MediaPicker('群', library: library)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MediaTile).first);
      await tester.pumpAndSettle();
      await dragThumb(tester);
      expect(library.pages.last, greaterThan(70));
      expect(library.pages.length, lessThan(10));
      expect(find.text('发送 (1)'), findsOneWidget);
    },
  );

  testWidgets('a folder with many files has the same draggable thumb', (
    tester,
  ) async {
    final folder = DocumentFolder(
      'example',
      List.generate(2000, (i) => FolderDocument('$i', '$i.txt', 100)),
    );
    await tester.pumpWidget(
      MaterialApp(home: DocumentPicker(choose: () async => folder)),
    );
    await tester.tap(find.text('打开文件夹'));
    await tester.pumpAndSettle();
    expect(find.text('0.txt'), findsOneWidget);
    expect(find.byType(Divider), findsNothing);
    final rows = find.byType(TrRow);
    final gap = tester.element(rows.first).trAdaptive.space(12);
    for (var i = 1; i <= 2; i++) {
      expect(
        tester.getTopLeft(rows.at(i)).dy -
            tester.getBottomLeft(rows.at(i - 1)).dy,
        closeTo(gap, .01),
      );
    }
    await dragThumb(tester);
    expect(find.text('0.txt'), findsNothing);
    expect(find.text('系统选择器'), findsOneWidget);
  });
  testWidgets(
    'avatar selection is image-only, single-tap and never sends a message',
    (tester) async {
      final library = _Library();
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: key, home: const Scaffold()),
      );
      final chosen = key.currentState!.push<LocalMedia>(
        MaterialPageRoute(builder: (_) => MediaPicker.avatar(library: library)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MediaTile), findsOneWidget);
      expect(find.text('原图上传'), findsNothing);
      expect(find.text('发送'), findsNothing);
      await tester.tap(find.byType(MediaTile));
      await tester.pumpAndSettle();
      expect(await chosen, same(library.photo));
      expect(library.photo.requestedOriginal, isNull);
    },
  );
  testWidgets(
    'changing accounts resets selections and confirmation names the target',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 750);
      addTearDown(tester.view.reset);
      final accounts = _Accounts();
      await tester.pumpWidget(
        MaterialApp(
          theme: trTheme(),
          home: CacheManagement(null, accounts: accounts),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('林一 · 1（当前账号）'), findsOneWidget);
      await tester.tap(find.text('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择清理账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('林夏 · 2'));
      await tester.pumpAndSettle();
      expect(find.text('全选'), findsOneWidget);
      expect(find.text('清理缓存'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('清理 2.0 KiB'));
      await tester.tap(find.text('清理 2.0 KiB'));
      await tester.pumpAndSettle();
      expect(find.textContaining('将清理林夏 · 2'), findsOneWidget);
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();
      expect(accounts.removed.single.$1, 'b');
      expect(accounts.removed.single.$2, {CacheKind.messages});
      await tester.ensureVisible(find.byTooltip('选择清理账号'));
      await tester.tap(find.byTooltip('选择清理账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本机全部账号'));
      await tester.pumpAndSettle();
      expect(find.text('共 2 个账号'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('清理 3.0 KiB'), findsOneWidget);
    },
  );
  testWidgets('mixed media keeps selection order and original flag', (
    tester,
  ) async {
    final library = _Library();
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: key, home: const Scaffold()),
    );
    final result = key.currentState!.push<List<PendingFile>>(
      MaterialPageRoute(builder: (_) => MediaPicker(me.name, library: library)),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, false);
    final tiles = find.byType(MediaTile);
    await tester.tap(tiles.last);
    await tester.pump();
    await tester.tap(tiles.first);
    await tester.pump();
    expect(tester.widget<MediaTile>(tiles.first).order, 2);
    expect(tester.widget<MediaTile>(tiles.last).order, 1);
    await tester.tap(find.text('原图上传'));
    await tester.pump();
    await tester.tap(find.text('发送 (2)'));
    await tester.pumpAndSettle();
    expect((await result)!.map((e) => e.name), ['b.mp4', 'a.jpg']);
    expect(library.photo.requestedOriginal, isTrue);
  });

  testWidgets(
    'cache manager confirms and clears only selected data on a phone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(350, 720);
      addTearDown(tester.view.reset);
      final cache = _Cache();
      await tester.pumpWidget(
        MaterialApp(theme: trTheme(), home: CacheManagement(cache)),
      );
      await tester.pumpAndSettle();
      expect(find.text('7.0 KiB'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('清理 7.0 KiB'), findsOneWidget);
      await tester.tap(find.text('取消全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理 1.0 KiB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(cache.sizes.length, 3);
      await tester.tap(find.text('清理 1.0 KiB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();
      expect(
        cache.sizes.keys,
        unorderedEquals([CacheKind.image, CacheKind.video]),
      );
      expect(find.text('6.0 KiB'), findsOneWidget);
    },
  );
}
