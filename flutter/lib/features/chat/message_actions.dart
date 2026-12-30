import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/windows_clipboard.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/bubble_menu.dart';
import 'forward_message.dart';

import '../../ui/feedback.dart';

enum _Action {
  copy('复制', LucideIcons.copy),
  copyImage('复制图片', LucideIcons.copy),
  reply('回复', LucideIcons.reply),
  forward('转发', LucideIcons.forward),
  sticker('添加到表情', LucideIcons.smilePlus),
  select('多选', LucideIcons.listChecks),
  edit('编辑', LucideIcons.pencil),
  recall('撤回', LucideIcons.undo2);

  const _Action(this.label, this.icon);
  final String label;
  final IconData icon;
}

class MessageActions {
  MessageActions(
    this.chat,
    this.timeline,
    this.message, {
    this.select,
    this.reply,
  });
  final ValueChanged<Message>? select;
  final ValueChanged<Message>? reply;
  final ChatController chat;
  final Timeline timeline;
  final Message message;

  List<_Action> _actions(BuildContext context) => [
    if (message.file == null) _Action.copy,
    if (message.file?.image == true &&
        Theme.of(context).platform == TargetPlatform.windows)
      _Action.copyImage,
    if (reply != null) _Action.reply,
    if (chat.forwardError(timeline, message) == null) _Action.forward,
    if (message.file?.image == true &&
        !chat.localOnly &&
        !timeline.room.readOnly &&
        message.file?.isInvalid != true)
      _Action.sticker,
    if (select != null) _Action.select,
    if (chat.canSend(timeline) && !timeline.isRecalled(message.id)) ...[
      if (message.editableBy(chat.me.id)) _Action.edit,
      if (timeline.canRecall(message, chat.me.id)) _Action.recall,
    ],
  ];

  // Keep EditableText's selection handles, including in rich mention spans.
  Widget toolbar(BuildContext context, EditableTextState state) {
    final range = state.textEditingValue.selection;
    final selected = range.isValid && !range.isCollapsed;
    return BubbleMenu.selection(
      state,
      actions: [
        for (final action in _actions(context))
          if (action != _Action.copy || !selected)
            _item(action, () {
              state.hideToolbar();
              if (action == _Action.forward ||
                  action == _Action.select ||
                  action == _Action.reply) {
                state.widget.focusNode.unfocus();
              }
              _run(state.context, action);
            }),
      ],
    );
  }

  BubbleOption _item(_Action action, VoidCallback onTap) => (
    label: action.label,
    icon: action.icon,
    danger: action == _Action.recall,
    onTap: onTap,
  );

  Future<void> menu(BuildContext context, Offset position) async {
    final options = _actions(context);
    if (options.isEmpty) return;
    final action = await showBubbleMenu<_Action>(
      context,
      position,
      (choose) => [
        for (final option in options) _item(option, () => choose(option)),
      ],
    );
    if (context.mounted && action != null) await _run(context, action);
  }

  Future<void> _run(BuildContext context, _Action action) async {
    if (!chat.repo.owns(timeline) || timeline.isRecalled(message.id)) return;
    final current = timeline.latestVersion(message);
    switch (action) {
      case _Action.copy:
        await Clipboard.setData(ClipboardData(text: current.text));
      case _Action.copyImage:
        if (current.file?.image != true) return;
        try {
          await copyWindowsImage(context, chat, timeline, current);
        } catch (e) {
          if (!chat.closed && context.mounted) {
            showFeedback(context, e is ChatError ? e.message : '复制图片失败，请重试');
          }
        }
      case _Action.reply:
        reply?.call(current);
      case _Action.forward:
        await showForwardMessage(context, chat, timeline, current);
      case _Action.sticker:
        final file = current.file;
        if (file == null || !file.image) return;
        try {
          await chat.addSticker(file.id);
          if (context.mounted) showFeedback(context, '已添加到表情包');
        } catch (e) {
          if (context.mounted) {
            showFeedback(
              context,
              e is ChatError ? e.message : '添加表情失败，请检查存储空间',
            );
          }
        }
      case _Action.select:
        select?.call(current);
      case _Action.edit:
        await showDialog<void>(
          context: context,
          animationStyle: context.dialogMotion,
          barrierDismissible: false,
          builder: (_) => _EditMessage(chat, timeline, current),
        );
      case _Action.recall:
        final mine = current.sender == chat.me.id;
        final agree = await showTrConfirm(
          context,
          '撤回这条消息？',
          current.file != null
              ? '聊天和文件列表会隐藏这个附件，已下载的副本仍会保留。'
              : mine
              ? '原消息将替换为撤回提示。'
              : '你正在撤回其他成员的消息。群成员会看到撤回提示。',
          '确认撤回',
        );
        if (!agree || !context.mounted) return;
        try {
          await chat.recallMessage(timeline, current);
        } on ChatError catch (e) {
          if (context.mounted) {
            showFeedback(context, e.message);
          }
        }
    }
  }
}

class _EditMessage extends StatefulWidget {
  const _EditMessage(this.chat, this.timeline, this.message);
  final ChatController chat;
  final Timeline timeline;
  final Message message;

  @override
  State<_EditMessage> createState() => _EditMessageState();
}

class _EditMessageState extends State<_EditMessage> {
  late Message base = widget.message;
  late final input = TextEditingController(text: base.text);
  bool saving = false;
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.chat.editMessage(widget.timeline, base, input.text);
      if (mounted) Navigator.pop(context);
    } on ChatError catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final current = widget.timeline.latestVersion(base);
      final changed = !saving && current.changeSeq != base.changeSeq;
      final invalid =
          !widget.chat.repo.live(widget.timeline) || current.recalled;
      return AlertDialog(
        title: TrText('编辑消息', style: context.ui.title),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        content: invalid
            ? Text(
                current.recalled
                    ? '这条消息已撤回'
                    : widget.timeline.room.readOnly
                    ? '当前私聊为只读'
                    : '当前会话已失效',
              )
            : SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: input,
                      minLines: 2,
                      maxLines: 7,
                      autofocus: true,
                      readOnly: saving,
                      decoration: const InputDecoration(hintText: '输入消息内容'),
                      onChanged: (_) => setState(() => error = null),
                    ),
                    if (changed) ...[
                      const SizedBox(height: 12),
                      Text('其他设备已修改这条消息', style: context.ui.caption),
                      const SizedBox(height: 6),
                      SelectableText(current.text),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() {
                            base = current;
                            input.text = current.text;
                            error = null;
                          }),
                          child: const Text('载入最新内容'),
                        ),
                      ),
                    ] else if (error != null || widget.chat.localOnly)
                      TrErrorLine(error ?? ChatController.disconnected),
                  ],
                ),
              ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(invalid ? '关闭' : '取消'),
          ),
          if (!invalid)
            FilledButton(
              onPressed:
                  saving ||
                      changed ||
                      widget.chat.localOnly ||
                      input.text.trim().isEmpty ||
                      input.text == base.text
                  ? null
                  : save,
              child: Text(saving ? '保存中…' : '保存'),
            ),
        ],
      );
    },
  );
}
