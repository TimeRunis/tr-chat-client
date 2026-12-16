import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/window_frame.dart';
import '../ui/controls.dart';

class DesktopWindow extends StatefulWidget {
  const DesktopWindow(this.child, {required this.navigator, super.key});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;
  static const channel = MethodChannel('tr_chat/window');

  static Widget wrap(GlobalKey<NavigatorState> navigator, Widget? child) =>
      Platform.isWindows ? DesktopWindow(child!, navigator: navigator) : child!;

  @override
  State<DesktopWindow> createState() => _DesktopWindowState();
}

class _DesktopWindowState extends State<DesktopWindow> {
  bool maximized = false;
  bool asking = false;
  static const channel = DesktopWindow.channel;
  static _DesktopWindowState? owner;

  @override
  void initState() {
    super.initState();
    owner = this;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'maximized') update(call.arguments as bool);
      if (call.method == 'requestClose') await requestClose();
    });
    channel.invokeMethod<bool>('maximized').then(update);
  }

  Future<void> requestClose() async {
    final root = widget.navigator.currentState?.overlay?.context;
    if (asking || root == null) return;
    asking = true;
    try {
      final choice = await showPanel<WindowCloseAction>(
        context: root,
        builder: (_) => const WindowCloseDialog(),
      );
      if (!mounted || choice == null) return;
      if (choice == WindowCloseAction.quit) {
        await channel.invokeMethod<void>('quit');
      } else if (await channel.invokeMethod<bool>('hide') != true && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('系统托盘暂时不可用，窗口已保持打开')));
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
    if (owner == this) {
      owner = null;
      channel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WindowFrame(
    maximized: maximized,
    onMinimize: () => channel.invokeMethod<void>('minimize'),
    onToggle: () => channel.invokeMethod<void>('toggle'),
    onClose: () => channel.invokeMethod<void>('close'),
    child: widget.child,
  );
}
