import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/data/attachment_cache.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/chat_repository.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';

import 'support/fixtures.dart';

class _Api extends PreviewApi {
  Completer<Person>? gate;
  int requests = 0;
  bool unreachable = false;
  final gaps = <(int?, int?, int?)>[];
  @override
  Future<({Person user, String token})> login(
    String account,
    String password,
  ) async => (user: profile, token: 'credential-123');
  @override
  Future<void> logout() async {}
  @override
  Future<Person> identity() async {
    if (gate != null) return gate!.future;
    if (unreachable) throw const ChatError('offline');
    return profile;
  }

  @override
  Future<List<Json>> list({bool progress = false, List<String>? ids}) async {
    requests++;
    if (unreachable) throw const ChatError('offline');
    return super.list(progress: progress, ids: ids);
  }

  @override
  Future<List<Person>> members(String id) async {
    requests++;
    return super.members(id);
  }

  @override
  Future<({List<Message> items, bool more})> history(
    String id, {
    int? before,
    int? after,
    int? limit,
  }) async {
    gaps.add((before, after, limit));
    return super.history(id, before: before, after: after, limit: limit);
  }

  @override
  Future<GroupFilePage> groupFiles(
    String id,
    FileCategory category,
    String? cursor,
  ) async {
    requests++;
    return super.groupFiles(id, category, cursor);
  }
}

Message _message(int i, {Attachment? file}) => Message(
  'm$i',
  '1',
  '2',
  'c$i',
  file == null ? '内容 $i' : '',
  DateTime.utc(2026, 10, 2, 0, 0, i),
  i,
  file: file,
);
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late MemoryStore store;
  late _Api api;
  late SessionController session;
  const server = 'https://chat.example.org';
  Future<Directory> directory(String key) async =>
      Directory('${root.path}/$key');
  void start() {
    api = _Api()..populate();
    session = SessionController(
      store,
      createApi: (uri, [token]) => api,
      cacheDirectory: directory,
    );
  }

  Future<void> login({String host = server}) async {
    await session.login(host, 'name', 'password');
    await _until(
      () => session.chat?.repo.loaded == true && !session.chat!.syncing,
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tr-offline-');
    store = MemoryStore();
    start();
    await session.restore();
  });
  tearDown(() async {
    session.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'offline restart restores the last mode and both palettes per account',
    () async {
      await login();
      final appearance = session.chat!.appearance;
      await appearance.save({
        'dark.other': 0xff123456,
        'light.mine': 0xff654321,
      });
      await Future.wait([
        appearance.setMode(ThemeMode.light),
        appearance.setMode(ThemeMode.dark),
      ]);
      session.dispose();
      start();
      api.unreachable = true;
      await session.restore();
      final restored = session.chat!.appearance;
      expect(restored.mode, ThemeMode.dark);
      expect(restored.colors, appearance.colors);
      await session.signOut(expired: true);
      api = _Api()..populate();
      await login(host: 'https://second.example.org');
      expect(session.chat!.appearance.mode, ThemeMode.system);
      expect(session.chat!.appearance.colors, isEmpty);
    },
  );

  test('cold start never waits for identity, sparse local pages do not advance sync', () async {
    await login();
    final first = session.chat!;
    final room = first.repo.rooms['1']!;
    await first.roster(room);
    final messages = [for (var i = 1; i <= 79; i++) _message(i)];
    first.repo.put(
      Conversation.fromJson(
        summary(latest: 79, membership: 'm1', last: messages.last),
      ),
    );
    first.repo.cache!.messages.put(room.room, [
      ...messages.take(35),
      ...messages.skip(49).take(15),
      ...messages.skip(65),
    ]);
    session.dispose();
    start();
    api.gate = Completer<Person>();
    api.rows.first = summary(latest: 79, membership: 'm1', last: messages.last);
    api.messages['1'] = messages;
    await session.restore().timeout(const Duration(seconds: 1));
    final chat = session.chat!;
    chat.select('1');
    final t = chat.active!;
    expect(t.room.title, '设计小组');
    expect(t.members[1].name, lin.name);
    expect(t.messages.length, 30);
    expect(t.messages.last.seq, 79);
    expect(t.synced, 0);
    await chat.load(t, older: true);
    await chat.load(t, older: true);
    expect(t.messages.map((m) => m.seq), [
      for (var i = 1; i <= 79; i++)
        if ((i <= 35 || i >= 50) && i != 65) i,
    ]);
    expect(t.hasOlder, isFalse);
    api.gate!.completeError(const ChatError('network unavailable'));
    await _until(() => chat.offline);
    expect(chat.error, isNull);
    expect(t.error, isNull);
    expect(api.requests, 0);
    expect(api.gaps, isEmpty);
    api.gate = null;
    await chat.sync();
    expect(chat.offline, isFalse);
    expect(t.showingLocal, isFalse);
    expect(t.synced, 79);
    expect(t.messages.map((m) => m.seq), [for (var i = 50; i <= 79; i++) i]);
    expect(api.gaps, [(null, 64, 1)]);
    await chat.load(t, older: true);
    expect(api.gaps.last, (50, null, 14));
  });

  test('already open conversations and cached files stay accessible during disconnection', () async {
    await login();
    final chat = session.chat!;
    final t = chat.repo.rooms['1']!;
    final cache = chat.repo.cache!;
    final src = File('tool/media/flutter_assets/preview/elephant-660-480.jpg');
    final pic = Attachment(
      'picture',
      'photo.jpg',
      await src.length(),
      'image/jpeg',
    );
    api.files.metadata[pic.id] = pic;
    api.files.paths[pic.id] = src;
    final doc = Attachment('document', 'notes.txt', 3, 'text/plain');
    api.files.paths[doc.id] = await File('${root.path}/test.txt')
        .writeAsString('abc');
    api.messages['1'] = [_message(1, file: pic), _message(2, file: doc)];
    await chat.groupFiles(t, FileCategory.all, null);
    await cache.warm(t.room, pic);
    await cache.warm(t.room, doc);
    await cache.clear({CacheKind.messages});
    api.unreachable = true;
    await chat.sync();
    expect(chat.offline, isTrue);
    session.dispose();
    start();
    api.unreachable = true;
    await session.restore();
    final next = session.chat!;
    await _until(() => next.offline);
    next.select('1');
    final local = next.active!;
    expect(local.messages, isEmpty);
    final files = await next.groupFiles(local, FileCategory.all, null);
    expect(files.items.map((f) => f.file.id), ['document', 'picture']);
    final images = await next.groupFiles(local, FileCategory.image, null);
    expect(images.items.single.file.id, 'picture');
    expect(
      await (await next.original(local, doc, (_) {})).readAsString(),
      'abc',
    );
    expect(await (await next.original(local, pic, (_) {})).length(), pic.size);
    expect(await next.repo.cache!.thumbnail(local.room, pic), isNotEmpty);
    await expectLater(
      next.original(
        local,
        const Attachment('missing', 'x', 3, 'text/plain'),
        (_) {},
      ),
      throwsA(isA<ChatError>()),
    );
    expect(api.requests, 0);
    expect(api.gaps, isEmpty);
    await next.repo.cache!.clear({CacheKind.file});
    expect(
      (await next.groupFiles(
        local,
        FileCategory.all,
        null,
      )).items.single.file.id,
      pic.id,
    );
  });

  test('sign out, switching users and changing servers retain isolated, clearable caches', () async {
    await login();
    final alice = session.caches.current!;
    final t = session.chat!.repo.rooms['1']!;
    await session.chat!.load(t);
    expect(t.messages.length, 7);
    final aSize = await session.caches.usage(alice);
    expect(aSize[CacheKind.messages], greaterThan(0));
    await session.signOut();
    expect(store.values.containsKey('trchat.session'), isFalse);
    expect(jsonEncode(store.values), isNot(contains('credential-123')));
    expect(
      (await session.caches.usage(alice))[CacheKind.messages],
      greaterThan(0),
    );
    session.dispose();
    start();
    await session.restore();
    expect(session.chat, isNull);
    api.profile = lin;
    api.rows.clear();
    await login();
    final bob = session.caches.current!;
    expect(bob.key, isNot(alice.key));
    expect(session.chat!.repo.rooms, isEmpty);
    await session.signOut();
    api = _Api()..populate();
    await login(host: 'https://another.example.org');
    final different = session.caches.current!;
    expect(different.key, isNot(alice.key));
    await session.signOut();
    api = _Api()..populate();
    await login();
    expect(session.caches.current!.key, alice.key);
    await session.chat!.load(session.chat!.repo.rooms['1']!);
    expect(api.gaps, isEmpty);
    expect(session.caches.accounts.length, 3);
    await session.caches.clear(different, {CacheKind.messages});
    expect(await session.caches.usage(different), isEmpty);
    expect(await session.caches.usage(alice), isNotEmpty);
    await session.caches.clear(null, CacheKind.values.toSet());
    expect(await session.caches.usage(null), isEmpty);
    expect(session.chat, isNotNull);
    expect(store.values['trchat.session'], contains('credential-123'));
  });

  test(
    'upgrade from a message-only database restores the local conversation',
    () async {
      const key = 'old-device';
      await store.write(
        'trchat.session',
        jsonEncode({
          'user': me.id,
          'server': server,
          'token': 'legacy',
          'queue': key,
        }),
      );
      final cache = AttachmentCache(await directory(key), api.files);
      final room = Conversation.fromJson(summary(membership: 'm1'));
      const oldFile = Attachment('old', 'old.txt', 3, 'text/plain');
      api.files.paths['old'] = await File('${root.path}/old.txt')
          .writeAsString('abc');
      await cache.warm(room, oldFile);
      cache.messages.put(room, [_message(2, file: oldFile), _message(3)]);
      await cache.close();
      api.unreachable = true;
      await session.restore();
      await _until(() => session.chat!.offline);
      final chat = session.chat!..select('1');
      expect(chat.active!.messages.map((e) => e.seq), [2, 3]);
      expect(
        (await chat.groupFiles(
          chat.active!,
          FileCategory.file,
          null,
        )).items.single.file.id,
        'old',
      );
      api.unreachable = false;
      await chat.sync();
      expect(chat.active!.room.title, '设计小组');
      expect(chat.active!.room.group, isTrue);
      await chat.repo.forget('1', 'm1');
      expect(chat.repo.cache!.messages.read(room, 2, 3), isNotEmpty);
      final repo = ChatRepository(
        api,
        me,
        Outbox(store, key),
        cache: chat.repo.cache,
      )..restore();
      expect(repo.rooms.containsKey('1'), isFalse);
    },
  );
}
