import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/application/desktop_window.dart';
import 'package:tr_chat/application/session_controller.dart';
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/registration.dart';
import 'package:tr_chat/features/login/login_page.dart';
import 'package:tr_chat/ui/theme.dart';

import '../test/support/fixtures.dart';

class _FormPreview extends PreviewApi {
  @override
  Future<RegistrationMode> registrationMode() async => RegistrationMode.invite;

  @override
  Future<void> register(Registration form, RegistrationMode mode) async =>
      throw const ChatError('离线预览不会创建账号', 400);

  @override
  Future<({Person user, String token})> login(
    String account,
    String password,
  ) async => throw const ChatError('离线预览无法登录', 400);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = SessionController(
    MemoryStore(),
    createApi: (_, [_]) => _FormPreview(),
  );
  await session.restore();
  session.address = 'https://chat.example.org';
  final navigator = GlobalKey<NavigatorState>();
  runApp(
    MaterialApp(
      navigatorKey: navigator,
      builder: (_, child) => DesktopWindow.wrap(navigator, child),
      debugShowCheckedModeBanner: false,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      theme: const Palette(false).theme,
      darkTheme: const Palette(true).theme,
      home: ListenableBuilder(
        listenable: session,
        builder: (_, _) => LoginPage(session),
      ),
    ),
  );
}
