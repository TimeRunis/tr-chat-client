import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/window_frame.dart';

class DesktopWindow extends StatefulWidget {
  const DesktopWindow(this.child, {super.key});
  final Widget child;
  static const channel = MethodChannel('tr_chat/window');

  static Widget wrap(BuildContext context, Widget? child) =>
      Platform.isWindows ? DesktopWindow(child!) : child!;

  @override
  State<DesktopWindow> createState() => _DesktopWindowState();
}

class _DesktopWindowState extends State<DesktopWindow> {
  bool maximized = false;
  static const channel = DesktopWindow.channel;
  static _DesktopWindowState? owner;

  @override
  void initState() {
    super.initState();
    owner = this;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'maximized') update(call.arguments as bool);
    });
    channel.invokeMethod<bool>('maximized').then(update);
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
