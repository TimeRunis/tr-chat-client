import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/file_drop_overlay.dart';

class AvatarDropTarget extends StatelessWidget {
  const AvatarDropTarget({
    super.key,
    required this.onDrop,
    required this.child,
  });
  final Future<void> Function(List<String>)? onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform != TargetPlatform.windows ||
        onDrop == null) {
      return child;
    }
    return Tooltip(
      message: '拖入一张图片更换头像',
      child: WindowsFileDrop(
        enabled: ModalRoute.isCurrentOf(context) == true,
        recipient: null,
        onDrop: (paths, _) => onDrop!(paths),
        child: child,
      ),
    );
  }
}

/// A single Windows view can contain multiple routes, including an outgoing
/// conversation during a transition. Only the visible one owns the drop area.
class WindowsFileDrop extends StatefulWidget {
  const WindowsFileDrop({
    super.key,
    required this.enabled,
    required this.recipient,
    required this.onDrop,
    required this.child,
  });

  final bool enabled;
  final String? recipient;
  final Future<void> Function(List<String> paths, bool original) onDrop;
  final Widget child;
  static const channel = OptionalMethodChannel('tr_chat/file_drop');

  @override
  State<WindowsFileDrop> createState() => _WindowsFileDropState();
}

class _WindowsFileDropState extends State<WindowsFileDrop> {
  static const channel = WindowsFileDrop.channel;
  static _WindowsFileDropState? owner;
  static int _serial = 0;
  final int _id = ++_serial;
  Rect? _bounds;
  bool? _original;
  bool _preparing = false;
  bool get _enabled => widget.enabled && !_preparing;
  ScrollableState? _scrollable;
  bool get _avatar => widget.recipient == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollable?.position.removeListener(_onScroll);
    _scrollable = _avatar ? Scrollable.maybeOf(context) : null;
    _scrollable?.position.addListener(_onScroll);
  }

  void _onScroll() {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncBounds(ratio));
  }

  void _syncBounds(double ratio) {
    if (!mounted) return;
    if (!_enabled) {
      _detach();
      return;
    }
    final box = context.findRenderObject() as RenderBox;
    var rect = (box.localToGlobal(Offset.zero) * ratio) & (box.size * ratio);
    final viewport = _scrollable?.context.findRenderObject();
    if (viewport is RenderBox) {
      rect = rect.intersect(
        (viewport.localToGlobal(Offset.zero) * ratio) & (viewport.size * ratio),
      );
      if (rect.isEmpty) {
        _detach();
        return;
      }
    }
    if (owner == this && rect == _bounds) return;
    owner = this;
    _bounds = rect;
    channel.setMethodCallHandler(_handle);
    channel.invokeMethod<void>('bounds', [
      rect.left.round(),
      rect.top.round(),
      rect.right.round(),
      rect.bottom.round(),
      _id,
    ]);
  }

  void _detach() {
    if (owner != this) return;
    owner = null;
    _bounds = null;
    channel.setMethodCallHandler(null);
    channel.invokeMethod<void>('bounds');
  }

  Future<void> _handle(MethodCall call) async {
    if (!mounted || owner != this || !_enabled) return;
    final args = call.arguments as List;
    if (args.first != _id) return;
    if (call.method == 'hover') {
      setState(() => _original = args[1] as bool?);
    } else if (call.method == 'drop') {
      final paths = (args[2] as List).cast<String>();
      if (paths.isEmpty || ModalRoute.of(context)?.isCurrent == false) return;
      setState(() {
        _original = null;
        _preparing = true;
      });
      try {
        await widget.onDrop(paths, args[1] as bool);
      } finally {
        if (mounted) setState(() => _preparing = false);
      }
    }
  }

  @override
  void didUpdateWidget(WindowsFileDrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _original = null;
  }

  @override
  void dispose() {
    _scrollable?.position.removeListener(_onScroll);
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (_, constraints) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncBounds(ratio));
        return Stack(
          fit: _avatar ? StackFit.passthrough : StackFit.expand,
          children: [
            widget.child,
            if (widget.enabled && (_original != null || _preparing))
              Positioned.fill(
                child: IgnorePointer(
                  child: _avatar
                      ? const AvatarDropOverlay()
                      : FileDropOverlay(
                          recipient: widget.recipient!,
                          original: _original ?? false,
                          preparing: _preparing,
                        ),
                ),
              ),
          ],
        );
      },
    );
  }
}
