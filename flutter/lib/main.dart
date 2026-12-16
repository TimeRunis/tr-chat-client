import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'application/session_controller.dart';
import 'application/incoming_files.dart';
import 'features/chat/incoming_files.dart';
import 'application/background_refresh.dart';
import 'data/device_notifications.dart';
import 'application/desktop_window.dart';
import 'data/device_store.dart';
import 'data/windows_sessions.dart';
import 'data/windows_update.dart';
import 'features/conversations/workspace.dart';
import 'features/login/login_page.dart';
import 'features/update_dialog.dart';
import 'ui/controls.dart';
import 'ui/theme.dart';

void main() {
  if (Platform.isWindows) WindowsUpdate.registerInstance();
  runApp(const TrChat());
}

@pragma('vm:entry-point')
Future<void> backgroundRefresh() async {
  WidgetsFlutterBinding.ensureInitialized();
  var success = false;
  try {
    success = await refreshMessages(
      const SecureStore(),
      DeviceNotifications(),
    ).timeout(const Duration(seconds: 22));
  } catch (_) {
    // A network outage or a locked keychain can postpone this refresh.
  }
  await DeviceNotifications.refresh.invokeMethod<void>('finish', success);
}

class TrChat extends StatefulWidget {
  const TrChat({super.key, this.store = const SecureStore()});
  final DeviceStore store;
  @override
  State<TrChat> createState() => _TrChatState();
}

class _TrChatState extends State<TrChat> with WidgetsBindingObserver {
  late final windows = Platform.isWindows && widget.store is SecureStore
      ? WindowsSessions()
      : null;
  late final session = SessionController(
    windows == null ? widget.store : WindowsStore(widget.store, windows!),
    windows: windows,
  );
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final inbox = IncomingFiles();

  Future<void> changeTheme(ThemeMode mode) async {
    final chat = session.chat;
    if (chat == null) return;
    try {
      await chat.appearance.setMode(mode);
      if (mounted && session.chat == chat) setState(() {});
    } catch (_) {
      if (mounted && session.chat == chat) {
        messenger.currentState?.showSnackBar(
          const SnackBar(content: Text('无法保存外观，请重试')),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    inbox.connect();
    session.restore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Focus can be temporarily lost to a permission prompt or system sheet.
    if (state == AppLifecycleState.inactive) return;
    session.chat?.visibility(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    inbox.dispose();
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final chat = session.chat;
      final navigator = GlobalObjectKey<NavigatorState>(chat ?? session);
      return MaterialApp(
        key: ObjectKey(chat),
        navigatorKey: navigator,
        scaffoldMessengerKey: messenger,
        title: 'TR Chat',
        builder: (context, child) => Actions(
          actions: {
            EditableTextTapOutsideIntent:
                CallbackAction<EditableTextTapOutsideIntent>(
                  onInvoke: (intent) {
                    intent.focusNode.unfocus();
                    return null;
                  },
                ),
          },
          child: chat == null
              ? DesktopWindow.wrap(navigator, child)
              : AccountTheme(chat, child: DesktopWindow.wrap(navigator, child)),
        ),
        debugShowCheckedModeBanner: false,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        theme: const Palette(false).theme,
        darkTheme: const Palette(true).theme,
        themeMode: chat?.appearance.mode ?? ThemeMode.system,
        home: session.restoring
            ? const Scaffold(body: Busy())
            : UpdateCheck(
                proxy: session.network.proxy,
                store: session.store,
                child: IncomingFileHost(
                  inbox,
                  chat,
                  child: chat != null
                      ? Workspace(
                          chat,
                          logout: session.signOut,
                          onTheme: changeTheme,
                        )
                      : LoginPage(session),
                ),
              ),
      );
    },
  );
}
