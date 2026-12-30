import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/registration_controller.dart';
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/registration.dart';
import 'package:tr_chat/features/login/login_page.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'support/fixtures.dart';

class _Api extends PreviewApi {
  @override
  Future<void> changePassword(String current, String next) async {}

  RegistrationMode mode = RegistrationMode.open;
  ChatError? submitError, loginError, probeError;
  final requests = <String>[];
  final bodies = <Map<String, String>>[];
  Completer<RegistrationMode>? delayed;

  @override
  Future<RegistrationMode> registrationMode() async {
    requests.add('check');
    if (probeError != null) throw probeError!;
    if (delayed != null) return delayed!.future;
    return mode;
  }

  @override
  Future<void> register(Registration form, RegistrationMode mode) async {
    requests.add('register');
    bodies.add(form.body(mode));
    if (submitError != null) throw submitError!;
  }

  @override
  Future<({Person user, String token})> login(
    String account,
    String password,
  ) async {
    requests.add('login');
    if (loginError != null) throw loginError!;
    return (user: me, token: 'test-device');
  }
}

const open = RegistrationMode.open;
const invite = RegistrationMode.invite;
const closed = RegistrationMode.closed;

void main() {
  late _Api api;
  late SessionController session;
  late MemoryStore store;
  setUp(() async {
    api = _Api();
    store = MemoryStore();
    session = SessionController(
      store,
      createApi: (uri, [token]) => api,
      cacheDirectory: (_) async => null,
    );
    await session.restore();
  });
  tearDown(() {
    session.dispose();
    api.close();
  });

  Future<void> showLogin(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: trTheme(),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        home: ListenableBuilder(
          listenable: session,
          builder: (_, _) => LoginPage(session),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> begin(WidgetTester tester) async {
    await showLogin(tester);
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '  Alice  ');
    await tester.enterText(find.byType(TextField).at(2), ' pass 123 ');
    await tester.pump();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.text('注册并登录'));
    await tester.pumpAndSettle();
  }

  test(
    'saved credentials are opt-in, scoped to a server, and survive logout',
    () async {
      const server = 'https://example.org';
      await session.login(server, 'alice', 'first');
      await session.signOut();
      expect(await session.savedLogin(), isNull);
      await session.login('$server/', ' alice ', ' p ass ', remember: true);
      expect(store.values['trchat.session'], isNot(contains('p ass')));
      await session.signOut();
      session.address = 'https://example.org:8443';
      expect(await session.savedLogin(), isNull);
      session.address = server;
      api.loginError = const ChatError('failed');
      await session.login(server, 'bob', 'incorrect', remember: true);
      expect(await session.savedLogin(), (
        account: 'alice',
        password: ' p ass ',
      ));
    },
  );

  test('the previous single saved login survives another account changing its password', () async {
    await session.login(session.address, 'alice', 'a', remember: true);
    await session.signOut();
    final key = store.values.keys.singleWhere(
      (k) => k.startsWith('trchat.login.'),
    );
    store.values[key] = jsonEncode({'account': 'alice', 'password': 'a'});
    await session.login(session.address, 'bob', 'b');
    await session.chat!.changePassword('b', 'b2');
    await session.signOut();
    expect(await session.savedLogins(), [
      (account: 'bob', password: null),
      (account: 'alice', password: 'a'),
    ]);
    await session.login(session.address, 'bob', 'b2', remember: true);
    await session.chat!.changePassword('b2', 'b3');
    await session.signOut();
    expect(await session.savedLogins(), [
      (account: 'bob', password: 'b3'),
      (account: 'alice', password: 'a'),
    ]);
  });

  testWidgets(
    'saved login fills masked fields and can be forgotten without logging in',
    (tester) async {
      await session.login(session.address, 'alice', 'secret', remember: true);
      await session.signOut();
      await showLogin(tester);
      final fields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(fields.first.controller!.text, 'alice');
      expect(fields.last.controller!.text, 'secret');
      expect(fields.last.obscureText, isTrue);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tester.tap(find.text('记住密码'));
      await tester.pumpAndSettle();
      expect(await session.savedLogin(), isNull);
      await tester.pumpWidget(const SizedBox());
      await showLogin(tester);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'alice',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets('successful opt-in remembers the login form', (tester) async {
    await showLogin(tester);
    await tester.enterText(find.byType(TextField).first, '  alice ');
    await tester.enterText(find.byType(TextField).last, 's ecret ');
    await tester.tap(find.text('记住密码'));
    await tester.pumpAndSettle();
    expect(await session.savedLogin(), isNull);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(await session.savedLogin(), (
      account: 'alice',
      password: 's ecret ',
    ));
    session.chat!.stop();
  });

  testWidgets(
    'login history fills opted-in passwords only and removes one entry',
    (tester) async {
      await session.login(session.address, 'alice', 'first', remember: true);
      await session.signOut();
      await session.login(session.address, 'ALICE', 'second', remember: true);
      await session.signOut();
      await session.login(session.address, 'bob', 'private');
      await session.signOut();
      expect((await session.savedLogins()).map((e) => e.account), [
        'bob',
        'ALICE',
      ]);
      expect(store.values.values.join(), isNot(contains('private')));
      await showLogin(tester);
      String field(int i) => tester
          .widget<TextField>(find.byType(TextField).at(i))
          .controller!
          .text;
      expect(field(0), 'bob');
      expect(field(1), isEmpty);
      Future<void> open() async {
        await tester.tap(find.byTooltip('选择登录账号'));
        await tester.pumpAndSettle();
        final field = tester.getRect(find.byType(TextField).first);
        final menu = tester.getRect(
          find.byKey(const ValueKey('login-account-menu')),
        );
        expect(menu.left, closeTo(field.left, .1));
        expect(menu.right, closeTo(field.right, .1));
        expect(menu.top - field.bottom, inInclusiveRange(0, 6));
      }

      await open();
      await tester.tap(find.text('ALICE'));
      await tester.pumpAndSettle();
      expect(field(0), 'ALICE');
      expect(field(1), 'second');
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      await tester.enterText(find.byType(TextField).first, 'other');
      await tester.pumpAndSettle();
      expect(field(1), isEmpty);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await open();
      await tester.tap(find.byTooltip('移除账号 bob'));
      await tester.pumpAndSettle();
      expect((await session.savedLogins()).single, (
        account: 'ALICE',
        password: 'second',
      ));
      expect(field(0), 'other');
      expect(find.byTooltip('移除账号 ALICE'), findsNothing);
      tester.view.physicalSize = const Size(1080, 760);
      await tester.pumpAndSettle();
      await open();
      await tester.tap(find.text('ALICE'));
      await tester.pumpAndSettle();
      expect(field(1), 'second');
      await open();
      await tester.tap(find.byTooltip('移除账号 ALICE'));
      await tester.pumpAndSettle();
      expect(field(0), isEmpty);
      expect(field(1), isEmpty);
      expect(find.byTooltip('选择登录账号'), findsNothing);
    },
  );

  testWidgets('login opens the existing About page before authentication', (
    tester,
  ) async {
    await showLogin(tester);
    await tester.tap(find.byTooltip('关于'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('自动检查更新'), findsOneWidget);
    expect(api.requests, ['check']);
  });

  test('limits count Unicode scalars and UTF-8 bytes independently', () {
    String? validate({
      String account = 'abc',
      String name = '',
      String password = '12345678',
    }) => Registration(
      account: account,
      displayName: name,
      password: password,
    ).validate(open);
    expect(validate(password: '🤍' * 7), isNotNull);
    expect(validate(password: '🤍' * 8), isNull);
    expect(validate(password: '🤍' * 256), isNull);
    expect(validate(password: '🤍' * 257), isNotNull);
    expect(validate(account: '  '), isNotNull);
    expect(validate(account: 'a\x7fb'), isNotNull);
    expect(validate(account: '汉' * 43), isNotNull);
    expect(validate(account: '\u0344' * 33), isNotNull);
    expect(validate(name: '字' * 86), isNotNull);
    expect(validate(name: 'a\u0080b'), isNotNull);
    expect(validate(account: 'a' * 128, name: '🤍' * 64), isNull);
  });

  testWidgets('closed hides registration and mode is refreshed on demand', (
    tester,
  ) async {
    api.mode = closed;
    await showLogin(tester);
    expect(find.text('注册账号'), findsNothing);
    expect(find.textContaining('请联系管理员'), findsOneWidget);
    api.mode = open;
    await tester.tap(find.byTooltip('刷新注册方式'));
    await tester.pumpAndSettle();
    expect(find.text('注册账号'), findsOneWidget);
    api.mode = invite;
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    expect(find.text('邀请码'), findsOneWidget);
    expect(api.requests, ['check', 'check', 'check']);
  });

  testWidgets('mode endpoint failure keeps existing login usable', (
    tester,
  ) async {
    api.probeError = const ChatError('offline');
    await showLogin(tester);
    expect(find.text('无法获取注册方式'), findsOneWidget);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('请填写账号和密码'), findsOneWidget);
  });

  testWidgets(
    'open skips optional fields and starts a separate device session',
    (tester) async {
      await begin(tester);
      expect(find.text('邀请码'), findsNothing);
      await submit(tester);
      expect(api.bodies.single, {'account': 'Alice', 'password': ' pass 123 '});
      expect(api.requests, ['check', 'check', 'register', 'login']);
      expect(session.chat?.me.id, me.id);
      expect(store.values['trchat.session'], isNot(contains('pass 123')));
      session.chat!.stop();
    },
  );

  testWidgets(
    'invite requires input, trims optional name and code and keeps fields on rejection',
    (tester) async {
      api.mode = invite;
      await begin(tester);
      await submit(tester);
      expect(api.bodies, isEmpty);
      expect(find.text('请填写邀请码'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), ' 小林 ');
      await tester.enterText(find.byType(TextField).at(3), ' code ');
      api.submitError = const ChatError('ignored', 403, null, 'INVITE_INVALID');
      await submit(tester);
      expect(api.bodies.single, {
        'account': 'Alice',
        'password': ' pass 123 ',
        'displayName': '小林',
        'inviteCode': 'code',
      });
      expect(find.textContaining('申请新码'), findsOneWidget);
      expect(api.requests, isNot(contains('login')));
      expect(find.text(' 小林 '), findsOneWidget);
    },
  );

  testWidgets(
    'a mode change while editing prompts for a code or disables registration',
    (tester) async {
      await begin(tester);
      api.submitError = const ChatError(
        'ignored',
        400,
        null,
        'INVITE_REQUIRED',
      );
      await submit(tester);
      expect(find.text('邀请码'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(3), 'code');
      api.mode = closed;
      api.submitError = const ChatError(
        'ignored',
        403,
        null,
        'REGISTRATION_CLOSED',
      );
      await submit(tester);
      expect(api.requests.last, 'check');
      expect(find.textContaining('请联系管理员'), findsOneWidget);
      expect(find.text('注册账号'), findsNothing);
      expect(find.text('登录'), findsOneWidget);
    },
  );

  testWidgets(
    'busy cooldown delays manual resubmission, duplicate account remains editable',
    (tester) async {
      await begin(tester);
      api.submitError = const ChatError(
        'ignored',
        503,
        Duration(seconds: 2),
        'SERVICE_BUSY',
      );
      await submit(tester);
      expect(find.textContaining('秒后重试'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.pump(const Duration(seconds: 2));
      api.submitError = const ChatError('ignored', 409, null, 'ACCOUNT_EXISTS');
      await submit(tester);
      expect(find.textContaining('账号已存在'), findsOneWidget);
      expect(api.requests, isNot(contains('login')));
    },
  );

  testWidgets(
    'lost registration reply checks login once instead of reposting',
    (tester) async {
      await begin(tester);
      api.submitError = const ChatError('timeout');
      api.loginError = const ChatError('网络异常');
      await submit(tester);
      expect(api.requests, ['check', 'check', 'register', 'login']);
      expect(find.textContaining('注册结果未确认'), findsOneWidget);
      expect(find.text('登录'), findsOneWidget);
      expect(find.text('  Alice  '), findsOneWidget);
    },
  );

  testWidgets(
    'successful registration followed by login failure offers login only',
    (tester) async {
      await begin(tester);
      api.loginError = const ChatError('网络异常');
      await submit(tester);
      expect(find.textContaining('账号已创建'), findsOneWidget);
      expect(find.text('注册并登录'), findsNothing);
      expect(store.values, isEmpty);
    },
  );

  test('a late response cannot change a different server mode', () async {
    final old = _Api()..delayed = Completer<RegistrationMode>();
    final other = SessionController(
      store,
      createApi: (uri, [token]) => uri.host == 'old.example' ? old : api,
    );
    final controller = RegistrationController(other);
    addTearDown(controller.dispose);
    addTearDown(other.dispose);
    controller.check('https://old.example');
    controller.check('https://new.example');
    await Future<void>.delayed(Duration.zero);
    expect(controller.mode, open);
    old.delayed!.complete(closed);
    await Future<void>.delayed(Duration.zero);
    expect(controller.mode, open);
  });
}
