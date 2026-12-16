import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:tr_chat/application/chat_controller.dart';
import 'package:tr_chat/application/desktop_window.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/data/live_connection.dart' as live;
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/features/conversations/workspace.dart';
import 'package:tr_chat/ui/theme.dart';

import '../test/support/fixtures.dart';

Future<File?> sampleFile(String name) async {
  if (Platform.isAndroid && kDebugMode) {
    final asset = await rootBundle.load('preview/$name');
    final file = File(
      path.join((await getTemporaryDirectory()).path, 'tr-preview-$name'),
    );
    return file.writeAsBytes(
      asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
    );
  }
  if (Platform.isWindows) {
    var dir = File(Platform.resolvedExecutable).parent;
    while (dir.path != dir.parent.path) {
      final file = File(
        path.join(dir.path, 'tool', 'media', 'flutter_assets', 'preview', name),
      );
      if (await file.exists()) return file;
      dir = dir.parent;
    }
  }
  return null;
}

Future<void> addMedia(PreviewApi api) async {
  const room = '8';
  final messages = <Message>[];
  for (final (name, sender) in [
    ('elephant-660-480.jpg', '2'),
    ('gecko-320-213.jpg', '1'),
    ('flower.mp4', '3'),
  ]) {
    final file = await sampleFile(name);
    if (file == null) return;
    final seq = messages.length + 1;
    final media = Attachment(
      'sample-$seq',
      name,
      await file.length(),
      name.endsWith('.mp4') ? 'video/mp4' : 'image/jpeg',
    );
    api.files.paths[media.id] = file;
    api.files.metadata[media.id] = media;
    messages.add(
      Message(
        media.id,
        room,
        sender,
        media.id,
        '',
        DateTime.now(),
        seq,
        file: media,
      ),
    );
  }
  messages.add(
    Message(
      'sample-4',
      room,
      '3',
      'sample-4',
      '@林一 看看这段视频。',
      DateTime.now(),
      4,
    ),
  );
  messages.add(
    Message('sample-5', room, '2', 'sample-5', '我也看到了。', DateTime.now(), 5),
  );
  api.messages[room] = messages;
  api.rows.add(
    summary(
      id: room,
      title: '影像分享',
      membership: 'm8',
      latest: messages.length,
      unread: 2,
      last: messages.last,
    ),
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = PreviewApi()..populate();
  await addMedia(api);
  final repo = ChatRepository(
    api,
    me,
    Outbox(MemoryStore(), 'preview'),
    cache: AttachmentCache(
      await AttachmentCache.directory('preview'),
      api.files,
    ),
  );
  final chat = ChatController(repo, () {});
  chat.live.state = live.ConnectionState.online;
  await chat.sync(full: true);
  final mode = ValueNotifier(ThemeMode.system);
  final navigator = GlobalKey<NavigatorState>();
  runApp(
    ValueListenableBuilder(
      valueListenable: mode,
      builder: (context, value, _) => MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) =>
            AccountTheme(chat, child: DesktopWindow.wrap(navigator, child)),
        debugShowCheckedModeBanner: false,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        theme: const Palette(false).theme,
        darkTheme: const Palette(true).theme,
        themeMode: value,
        home: Workspace(
          chat,
          logout: () => chat.select(null),
          onTheme: (v) {
            chat.appearance.setMode(v);
            mode.value = v;
          },
        ),
      ),
    ),
  );
}
