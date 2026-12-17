import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'application/session_controller.dart';
import 'application/update_schedule.dart';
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
  late final loginUpdates = UpdateSchedule(session.store);
  final inbox = IncomingFiles();
  static const connectivity = MethodChannel('tr_chat/connectivity');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DesktopWindow.focused.addListener(_visibility);
    _visibility();
    if (Platform.isAndroid) {
      connectivity.setMethodCallHandler((call) async {
        if (call.method == 'available') session.chat?.networkAvailable();
      });
    }
    inbox.connect();
    session.restore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visibility();
  }

  void _visibility() {
    final resumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    session.visibility(
      resumed && (windows == null || DesktopWindow.focused.value),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DesktopWindow.focused.removeListener(_visibility);
    if (Platform.isAndroid) connectivity.setMethodCallHandler(null);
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
              : AccountTheme(
                  chat,
                  child: DesktopWindow.wrap(navigator, child, chat),
                ),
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
                schedule: chat?.updates ?? loginUpdates,
                child: IncomingFileHost(
                  inbox,
                  chat,
                  child: chat != null
                      ? Workspace(chat, logout: session.signOut)
                      : LoginPage(session),
                ),
              ),
      );
    },
  );
}
