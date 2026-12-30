import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import 'chat_controller.dart';
import 'desktop_tray.dart';
import '../ui/controls.dart';
import '../ui/window_frame.dart';
import '../ui/tray_menu.dart';

import '../ui/feedback.dart';

class WindowPreferences {
  const WindowPreferences(this.close, this.minimizeToTray);
  final WindowCloseAction close;
  final bool minimizeToTray;

  static Future<WindowPreferences> read() async {
    final values = await DesktopWindow.channel.invokeMapMethod<String, Object>(
      'windowPreferences',
    );
    return WindowPreferences(
      WindowCloseAction.values.asNameMap()[values?['close']] ??
          WindowCloseAction.ask,
      values?['minimizeToTray'] == true,
    );
  }

  static Future<void> setClose(WindowCloseAction action) =>
      DesktopWindow.channel.invokeMethod<void>('setCloseAction', action.name);

  static Future<void> setMinimize(bool tray) =>
      DesktopWindow.channel.invokeMethod<void>('setMinimizeToTray', tray);
}

class DesktopWindow extends StatefulWidget {
  const DesktopWindow(
    this.child, {
    required this.navigator,
    this.chat,
    super.key,
  });
  final Widget child;
  final ChatController? chat;
  final GlobalKey<NavigatorState> navigator;
  static final focused = ValueNotifier<bool>(false);
  static const channel = MethodChannel('tr_chat/window');

  static Widget wrap(
    GlobalKey<NavigatorState> navigator,
    Widget? child, [
    ChatController? chat,
  ]) => Platform.isWindows
      ? DesktopWindow(child!, navigator: navigator, chat: chat)
      : child!;

  @override
  State<DesktopWindow> createState() => _DesktopWindowState();
}

class _DesktopWindowState extends State<DesktopWindow> {
  DesktopTray? tray;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateTray();
  }

  @override
  void didUpdateWidget(DesktopWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateTray();
  }

  void _updateTray() {
    if (widget.chat != tray?.chat) {
      tray?.dispose();
      tray = widget.chat == null ? null : DesktopTray(widget.chat!, channel);
    }
    tray?.updateTheme(context);
  }

  bool maximized = false;
  bool asking = false;
  static const channel = DesktopWindow.channel;
  static _DesktopWindowState? owner;

  @override
  void initState() {
    super.initState();
    owner = this;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'trayRender') {
        final request = call.arguments as List<Object?>;
        if (tray != null) {
          await tray!.render(request);
        } else if (mounted) {
          final pixels = await trayPixels(
            view: View.of(context),
            theme: Theme.of(context),
            size: TrayMenu.size(request[2] as int),
            scale: (request[3] as int) / 96,
            child: const TrayMenu(cards: [], count: 0, flashing: false),
          );
          if (mounted && tray == null) {
            await channel.invokeMethod<void>('trayPixels', [
              request.first,
              pixels,
            ]);
          }
        }
      }
      if (call.method == 'trayIgnore') tray?.ignore();
      if (call.method == 'trayOpen') tray?.open(call.arguments as String);
      if (call.method == 'focused') {
        DesktopWindow.focused.value = call.arguments as bool;
      }
      if (call.method == 'maximized') update(call.arguments as bool);
      if (call.method == 'requestClose') await requestClose();
    });
    channel.invokeMethod<bool>('maximized').then(update);
    channel.invokeMethod<bool>('focused').then((active) {
      if (mounted && active != null) DesktopWindow.focused.value = active;
    });
  }

  Future<void> requestClose() async {
    final root = widget.navigator.currentState?.overlay?.context;
    if (asking || root == null) return;
    asking = true;
    try {
      var action = WindowCloseAction.ask;
      try {
        action = (await WindowPreferences.read()).close;
      } on PlatformException {
        // Keep the close prompt available when preferences cannot be read.
      }
      if (!mounted || !root.mounted) return;
      if (action == WindowCloseAction.ask) {
        final choice = await showTrPanel<WindowCloseChoice>(
          context: root,
          builder: (_) => const WindowCloseDialog(),
        );
        if (!mounted || choice == null) return;
        action = choice.action;
        if (choice.remember) {
          try {
            await WindowPreferences.setClose(action);
          } on PlatformException {
            if (mounted) {
              showFeedback(context, '无法保存关闭偏好，请重试');
            }
            return;
          }
        }
      }
      if (!mounted) return;
      if (action == WindowCloseAction.quit) {
        await channel.invokeMethod<void>('quit');
      } else if (await channel.invokeMethod<bool>('hide') != true && mounted) {
        showFeedback(context, '系统托盘暂时不可用，窗口已保持打开');
      }
    } finally {
      asking = false;
    }
  }

  void update(bool? next) {
    if (mounted && next != null && next != maximized) {
      setState(() => maximized = next);
    }
  }

  @override
  void dispose() {
    tray?.dispose();
    if (owner == this) {
      owner = null;
      channel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // The framework frame no longer shrinks the child's MediaQuery or wraps
    // the navigator in an Overlay; keep both here so layouts below the
    // caption see the reduced height and caption tooltips can cross into the
    // conversation area. FrameHit in win32_window.cpp mirrors 42/138.
    final bar = context.trAdaptive.componentSize(42);
    return Overlay.wrap(
      child: MediaQuery(
        data: media.copyWith(
          size: Size(
            media.size.width,
            (media.size.height - bar).clamp(0.0, double.infinity),
          ),
        ),
        child: TrWindowFrame(
          title: 'TR Chat',
          leading: const BrandMark(size: 22),
          isMaximized: maximized,
          // The frame squares the corners itself while maximized and
          // restores the default 8px radius afterwards; DWM clips at its
          // own ~8px corner, so a larger drawn radius would leave lenses.
          onMinimize: () => channel.invokeMethod<void>('minimize'),
          onToggleMaximize: () => channel.invokeMethod<void>('toggle'),
          onClose: () => channel.invokeMethod<void>('close'),
          child: widget.child,
        ),
      ),
    );
  }
}
