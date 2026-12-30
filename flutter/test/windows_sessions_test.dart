import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/data/windows_sessions.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/registration.dart';
import 'package:tr_chat/features/login/login_page.dart';

import 'support/fixtures.dart';

class _Api extends PreviewApi {
  int logins = 0, logouts = 0;

  @override
  Future<RegistrationMode> registrationMode() async => RegistrationMode.open;

  @override
  Future<({Person user, String token})> login(
    String account,
    String password,
  ) async {
    logins++;
    profile = account == 'Bob' ? lin : me;
    return (user: profile, token: 'device-${profile.id}');
  }

  @override
  Future<void> logout() async {
    logouts++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const server = 'https://chat.example.org';
  const key = 'trchat.session';
  late Directory root;
  late MemoryStore shared;
  late _Api firstApi, secondApi;
  late SessionController first, second;

  SessionController window(_Api api) {
    final locks = WindowsSessions(directory: () async => root);
    return SessionController(
      WindowsStore(shared, locks),
      windows: locks,
      createApi: (_, [token]) => api,
      cacheDirectory: (_) async => null,
    );
  }

  group('Windows local sessions', () {
    setUp(() async {
      root = await Directory.systemTemp.createTemp('tr-windows-');
      shared = MemoryStore();
      first = window(firstApi = _Api());
      second = window(secondApi = _Api());
    });
    tearDown(() async {
      first.dispose();
      second.dispose();
      firstApi.close();
      secondApi.close();
      await root.delete(recursive: true);
    });

    test(
      'second launch and duplicate login leave the primary online',
      () async {
        await first.restore();
        await first.login(server, 'Alice', 'password', remember: true);
        final original = first.chat;
        expect(original, isNotNull);
        final saved = shared.values[key];
        await second.restore();
        expect(second.chat, isNull);
        expect(second.error, contains('当前已登录账号 Alice'));
        expect(await second.savedLogin(), isNull);
        expect(second.canRestore, isFalse);
        await second.login('$server/', ' aLiCE ', 'password');
        expect(secondApi.logins, 0);
        expect(second.chat, isNull);
        expect(first.chat, same(original));
        expect(first.chat!.closed, isFalse);
        expect(firstApi.logouts, 0);
        expect(shared.values[key], saved);
        await second.login(server, 'Bob', 'password', remember: true);
        expect(second.chat!.me.id, lin.id);
        await second.signOut();
        expect(await second.savedLogins(), [
          (account: 'Bob', password: 'password'),
        ]);
        expect(secondApi.logouts, 1);
        expect(firstApi.logouts, 0);
        expect(shared.values[key], saved);
        await first.signOut();
        expect((await first.savedLogin())?.account, 'Alice');
        await second.login(server, 'Alice', 'password');
        expect(second.chat, isNotNull);
      },
    );

    test(
      'simultaneous launches allow only one restore, including legacy sessions',
      () async {
        shared.values[key] = jsonEncode({
          'server': server,
          'user': me.id,
          'displayName': me.name,
          'token': 'previous',
          'queue': 'cached',
        });
        await Future.wait([first.restore(), second.restore()]);
        final windows = [first, second];
        final other = windows.singleWhere((s) => s.chat == null);
        expect(other.error, contains(me.name));
        expect(other.restoring, isFalse);
        expect(other.busy, isFalse);
        await other.login(server, 'Alice', 'password');
        expect(firstApi.logins + secondApi.logins, 0);
        expect(shared.values[key], contains('previous'));
      },
    );

    test('a fresh process can restore once the owning window closes', () async {
      await first.restore();
      await first.login(server, 'Alice', 'password');
      final saved = shared.values[key];
      first.dispose();
      first = window(firstApi);
      await second.restore();
      expect(second.chat, isNotNull);
      expect(secondApi.logins, 0);
      expect(shared.values[key], saved);
    });

    testWidgets(
      'another window shows the signed-in account on the login page',
      (tester) async {
        await tester.runAsync(() async {
          await first.restore();
          await first.login(server, 'Alice', 'password');
          await second.restore();
        });
        await tester.pumpWidget(MaterialApp(home: LoginPage(second)));
        await tester.pumpAndSettle();
        expect(find.textContaining('当前已登录账号 Alice'), findsOneWidget);
        expect(find.text('登录 TR Chat'), findsOneWidget);
        expect(find.byType(TextField), findsNWidgets(2));
      },
    );
  }, skip: !Platform.isWindows);
}
