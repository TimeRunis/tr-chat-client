import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'motion.dart';
import 'chat_colors.dart';

class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.focus,
    this.attach,
    required this.onEmoji,
    required this.emojiOpen,
    this.pasteFiles,
    this.expanded = false,
    required this.onChanged,
    required this.submit,
    required this.enterToSend,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback? attach;
  final VoidCallback onEmoji;
  final bool emojiOpen;
  final Future<bool> Function()? pasteFiles;
  final bool expanded;
  final ValueChanged<String> onChanged;
  final bool Function(String) submit;
  final bool enterToSend;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  TextEditingController get _text => widget.controller;
  FocusNode get _focus => widget.focus;
  Future<void> _paste(VoidCallback pasteText) async {
    final handled = await widget.pasteFiles!();
    if (!handled && mounted && _focus.hasFocus) pasteText();
  }

  Widget _pasteMenu(BuildContext context, EditableTextState editor) {
    final items = editor.contextMenuButtonItems;
    final index = items.indexWhere(
      (item) => item.type == ContextMenuButtonType.paste,
    );
    final paste = ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      onPressed: () {
        editor.hideToolbar();
        _paste(() => editor.pasteText(SelectionChangedCause.toolbar));
      },
    );
    if (index < 0) {
      items.insert(0, paste);
    } else {
      items[index] = paste;
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editor.contextMenuAnchors,
      buttonItems: items,
    );
  }

  void _send() {
    if (_text.text.trim().isEmpty) return;
    if (widget.submit(_text.text)) {
      _text.clear();
      if (!widget.emojiOpen) _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final windows = Theme.of(context).platform == TargetPlatform.windows;
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    // Switching trays must not also resize a multiline draft.
    final maxLines = mobile && MediaQuery.sizeOf(context).height < 600 ? 3 : 6;
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => AnimatedContainer(
        duration: context.feedbackTime,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: ui.canvas,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: _focus.hasFocus
                ? context.accent.withValues(alpha: .72)
                : ui.line,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .065),
              blurRadius: 14,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: mobile && context.feedbackTime != Duration.zero
            ? AnimatedSize(
                duration: context.feedbackTime,
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: child,
              )
            : child,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(17, 7, 7, 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Focus(
                onKeyEvent: (node, event) {
                  // A held paste shortcut must not send the same batch again.
                  if (widget.pasteFiles != null &&
                      event is KeyRepeatEvent &&
                      ((event.logicalKey == LogicalKeyboardKey.keyV &&
                              HardwareKeyboard.instance.isControlPressed) ||
                          (event.logicalKey == LogicalKeyboardKey.insert &&
                              HardwareKeyboard.instance.isShiftPressed))) {
                    return KeyEventResult.handled;
                  }
                  if (widget.enterToSend &&
                      event.logicalKey == LogicalKeyboardKey.enter &&
                      !HardwareKeyboard.instance.isShiftPressed &&
                      _text.value.composing.isCollapsed) {
                    if (event is KeyDownEvent) _send();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Actions(
                  actions: {
                    if (widget.pasteFiles != null)
                      PasteTextIntent: _PasteAction(_paste),
                  },
                  child: TextField(
                    contextMenuBuilder: widget.pasteFiles == null
                        ? const TextField().contextMenuBuilder
                        : _pasteMenu,
                    controller: _text,
                    focusNode: _focus,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    minLines: 1,
                    maxLines: maxLines,
                    onChanged: widget.onChanged,
                    decoration:
                        InputDecoration.collapsed(
                          hintText: windows ? '输入消息或拖入文件…' : '输入消息…',
                        ).copyWith(
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 11,
                          ),
                          isCollapsed: false,
                          filled: false,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextFieldTapRegion(
              child: IconButton(
                tooltip: widget.emojiOpen ? '切换到键盘' : '表情包',
                onPressed: widget.onEmoji,
                style: IconButton.styleFrom(minimumSize: const Size.square(44)),
                icon: Icon(
                  widget.emojiOpen ? LucideIcons.keyboard : LucideIcons.smile,
                  color: context.accent,
                  size: windows ? 22 : 25,
                ),
              ),
            ),
            TextFieldTapRegion(
              child: ValueListenableBuilder(
                valueListenable: _text,
                builder: (context, value, _) =>
                    value.text.trim().isEmpty && widget.attach != null
                    ? IconButton(
                        tooltip: windows
                            ? '选择文件'
                            : widget.expanded
                            ? '收起附件'
                            : '发送附件',
                        onPressed: widget.attach,
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(44),
                        ),
                        icon: AnimatedRotation(
                          turns: widget.expanded ? .125 : 0,
                          duration: context.feedbackTime,
                          curve: Curves.easeOutCubic,
                          child: Icon(
                            windows
                                ? LucideIcons.paperclip
                                : LucideIcons.circlePlus,
                            color: context.accent,
                            size: windows ? 22 : 25,
                          ),
                        ),
                      )
                    : IconButton.filled(
                        tooltip: '发送',
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(44),
                          backgroundColor: context.chatColor(ChatColor.accent),
                          foregroundColor: readableOn(
                            context.chatColor(ChatColor.accent),
                          ),
                          disabledBackgroundColor: ui.soft,
                          disabledForegroundColor: ui.muted,
                        ),
                        onPressed: value.text.trim().isEmpty ? null : _send,
                        icon: const Icon(LucideIcons.arrowUp, size: 20),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PasteAction extends Action<PasteTextIntent> {
  _PasteAction(this.paste);
  final Future<void> Function(VoidCallback) paste;

  @override
  void invoke(PasteTextIntent intent) {
    // Flutter only exposes its standard action during the synchronous call.
    final fallback = callingAction;
    paste(() => fallback?.invoke(intent));
  }
}

class AttachmentTray extends StatelessWidget {
  const AttachmentTray({
    super.key,
    required this.media,
    required this.file,
    required this.xPost,
  });
  final VoidCallback media, file, xPost;

  @override
  Widget build(BuildContext context) {
    Widget action(String label, IconData icon, VoidCallback onTap) => Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 30, color: context.accent),
              const SizedBox(height: 10),
              Text(label, style: context.ui.caption.copyWith(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
    return Material(
      color: context.ui.panel,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            action('图片', LucideIcons.image, media),
            action('文件', LucideIcons.folder, file),
            action('X 链接解析', LucideIcons.link, xPost),
          ],
        ),
      ),
    );
  }
}
