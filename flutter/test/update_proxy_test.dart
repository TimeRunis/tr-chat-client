import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/app_update.dart';
import 'package:tr_chat/data/update_proxies.dart';
import 'package:tr_chat/domain/network_settings.dart';
import 'package:tr_chat/features/conversations/general_page.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'support/fixtures.dart';

final _first = Uri.parse('https://one.example/');
final _second = Uri.parse('https://two.example/github/');

class _LoopbackHttp extends HttpOverrides {}

class _Sites extends UpdateProxies {
  _Sites()
    : super(MemoryStore(), NetworkSettings(Uri.parse('https://chat.example')));
  @override
  Future<List<Uri>> sites() async => [_first, _second];
}

class _Adapter implements HttpClientAdapter {
  final urls = <String>[];
  bool failSecond = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    urls.add(options.uri.toString());
    expect(options.headers.containsKey('Authorization'), isFalse);
    if (options.uri.host == 'api.github.com') {
      return ResponseBody.fromString(jsonEncode({'tag_name': 'v2.0.0'}), 200);
    }
    if (options.uri.host == _first.host) {
      return ResponseBody.fromString('bad', 200);
    }
    if (options.uri.host == _second.host && failSecond) {
      return ResponseBody.fromString('', 503);
    }
    return ResponseBody.fromString('zip', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('automatic and manual checks use GitHub metadata with the current mirror order', () async {
    final adapter = _Adapter();
    final service = UpdateService(
      null,
      readVersion: () async => '1.0.0',
      adapter: adapter,
    );
    addTearDown(service.close);
    final proxies = _Sites();
    expect((await service.check(proxies: proxies))!.mirrors, [_first, _second]);
    await proxies.save((mode: UpdateProxyMode.manual, site: _second));
    expect((await service.check(proxies: proxies))!.mirrors, [_second]);
    expect(
      adapter.urls,
      everyElement('https://api.github.com/repos/$repository/releases/latest'),
    );
  });

  test(
    'anonymous server list, manual choice, isolation and disabled route',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final store = MemoryStore();
      final network = NetworkSettings(
        Uri.parse('http://127.0.0.1:${server.port}/chat'),
      );
      final proxies = UpdateProxies(store, network);
      var calls = 0;
      var entries = [
        _first.toString(),
        'http://plain/',
        'https://user:pwd@host/',
        'https://host/?key=1',
        _second.toString(),
        _first.toString(),
      ];
      server.listen((request) async {
        calls++;
        expect(request.uri.path, '/chat/api/v1/github-proxies');
        expect(request.headers.value('Authorization'), isNull);
        request.response.write(
          jsonEncode({
            'data': {'items': entries},
          }),
        );
        await request.response.close();
      });
      expect(await proxies.resolve(), [_first, _second]);
      await proxies.save((mode: UpdateProxyMode.manual, site: _second));
      expect(await UpdateProxies(store, network).resolve(), [_second]);
      entries = [_first.toString()];
      expect(await proxies.resolve(), isEmpty);
      await proxies.save((mode: UpdateProxyMode.disabled, site: null));
      expect(await proxies.resolve(), isEmpty);
      expect(calls, 3);
      final other = UpdateProxies(
        store,
        NetworkSettings(Uri.parse('https://chat.example')),
      );
      expect((await other.read()).mode, UpdateProxyMode.automatic);
      await proxies.save((mode: UpdateProxyMode.automatic, site: null));
      expect(await proxies.resolve(), [_first]);
    }, _LoopbackHttp()),
  );

  testWidgets('manual station picker keeps window preferences off Android', (
    tester,
  ) async {
    final proxies = _Sites();
    await tester.pumpWidget(
      MaterialApp(theme: trTheme(), home: GeneralPage(proxies)),
    );
    await tester.pumpAndSettle();
    expect(find.text('关闭窗口时'), findsNothing);
    final picker = find.byType(TrSelect<UpdateProxyChoice>);
    expect(picker, findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text(_second.toString()));
    await tester.pumpAndSettle();
    expect(await proxies.resolve(), [_second]);
    expect(find.text(_second.toString()), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(await proxies.resolve(), isEmpty);
    expect(find.textContaining('直接从 GitHub'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动'));
    await tester.pumpAndSettle();
    expect(await proxies.resolve(), [_first, _second]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test(
    'release download rejects wrong SHA-256, tries next mirror, then GitHub',
    () async {
      final root = await Directory.systemTemp.createTemp('tr-update-proxies-');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => root.path);
      final adapter = _Adapter();
      final service = UpdateService(null, adapter: adapter);
      addTearDown(() async {
        service.close();
        messenger.setMockMethodCallHandler(paths, null);
        await root.delete(recursive: true);
      });
      final url = Uri.parse(
        '$releases/download/v2.0.0/tr-chat-2.0.0-windows-x64.zip',
      );
      final asset = (
        url: url,
        hash: sha256.convert(utf8.encode('zip')).toString(),
        size: 3,
        extension: 'zip',
      );
      Future<File> download(CancelToken token) =>
          service.download(asset, token, (_, _) {}, mirrors: [_first, _second]);
      expect(await (await download(CancelToken())).readAsString(), 'zip');
      expect(adapter.urls, ['$_first$url', '$_second$url']);
      adapter.urls.clear();
      adapter.failSecond = true;
      expect(await (await download(CancelToken())).readAsString(), 'zip');
      expect(adapter.urls, ['$_first$url', '$_second$url', url.toString()]);
      adapter.urls.clear();
      await expectLater(
        download(CancelToken()..cancel()),
        throwsA(isA<DioException>()),
      );
      expect(adapter.urls, isEmpty);
    },
  );
}
