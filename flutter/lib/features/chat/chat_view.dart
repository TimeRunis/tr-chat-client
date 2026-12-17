import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../application/windows_clipboard.dart';
import '../../application/windows_file_drop.dart';
import '../../data/chat_api.dart';
import '../../data/local_files.dart';
import '../../ui/file_card.dart';
import '../../ui/mention_button.dart';
import '../../ui/message_scroll.dart';
import '../../ui/message_selection.dart';
import '../../ui/motion.dart';
import '../../ui/media_bubble.dart';
import 'thumbnail.dart';
import 'image_gallery.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/conversation_transition.dart';
import '../../ui/chat_colors.dart';
import '../../ui/composer.dart';
import '../../ui/theme.dart';
import '../groups/group_dialog.dart';
import '../groups/group_files.dart';
import 'message_row.dart';
import 'message_actions.dart';
import 'forward_message.dart';
import '../../ui/selection_bar.dart';
import 'media_picker.dart';
import 'sticker_panel.dart';
import 'document_picker.dart';
import 'attachment_confirmation.dart';
import 'mentions.dart';
import 'people.dart';
import 'chat_avatar.dart';

class ChatView extends StatefulWidget {
  final ChatController chat;
  final Timeline timeline;
  final Widget? leading;
  final VoidCallback? onBack;
  final bool workspaceVisible;
  const ChatView(
    this.chat,
    this.timeline, {
    super.key,
    this.leading,
    this.onBack,
    this.workspaceVisible = true,
  });
  @override
  State<ChatView> createState() => _ChatViewState();
}

enum _ComposerPanel { closed, attachments, emoji }

class _ChatViewState extends State<ChatView> {
  final _messages = MessageScroll();
  ScrollController get scroll => _messages.controller;
  int _dismissedThrough = 0;
  bool _jumping = false;
  String? _highlight;

  late final draft = TextEditingController(text: t.draft);
  final focus = FocusNode();
  bool picking = false;
  _ComposerPanel panel = _ComposerPanel.closed;
  bool get tray => panel != _ComposerPanel.closed;
  bool get emojiOpen => panel == _ComposerPanel.emoji;
  TextSelection? _caret;
  final _selected = <String, Message>{};
  final _beforeDrag = <String, Message>{};
  bool _batchBusy = false;
  bool get selecting => _selected.isNotEmpty || _batchBusy;

  void _toggleMessage(Message message) {
    if (_batchBusy || !mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      panel = _ComposerPanel.closed;
      if (_selected.remove(message.id) == null) _selected[message.id] = message;
    });
  }

  void _selectArea(Rect area) {
    if (_batchBusy || !selecting) return;
    final items = t.messages;
    final next = {..._beforeDrag};
    for (final index in _messages.intersecting(area)) {
      final n = items.length + t.pending.length - index - 1;
      if (n < 0 || n >= items.length) continue;
      final message = items[n];
      if (!message.recalled) next[message.id] = message;
    }
    if (next.length == _selected.length &&
        _selected.keys.every(next.containsKey)) {
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..addAll(next);
    });
  }

  void _cancelSelection() {
    if (!_batchBusy) setState(_selected.clear);
  }

  Future<void> _batch({required bool recall}) async {
    if (_batchBusy || _selected.isEmpty) return;
    final messages = _selected.values.toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    final action = recall ? '撤回' : '转发';
    Timeline? target;
    if (recall) {
      if (!await confirm(
        context,
        '撤回这 ${messages.length} 条消息？',
        '所有成员将看到撤回提示。已下载的附件副本仍会保留。',
        '确认撤回',
      )) {
        return;
      }
    } else {
      target = await chooseBatchRecipient(context, chat, t, messages);
      if (target == null) return;
    }
    if (!mounted || chat.active != t) return;
    setState(() => _batchBusy = true);
    var done = 0;
    String? failure;
    try {
      for (final message in messages) {
        if (!mounted || chat.closed || chat.active != t) break;
        try {
          if (recall) {
            await chat.recallMessage(t, message);
          } else {
            await chat.forwardMessage(t, message, target!);
          }
          done++;
          _selected.remove(message.id);
        } on ChatError catch (e) {
          failure = e.message;
          break;
        }
      }
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
    if (mounted && !chat.closed) {
      chat.inform(
        failure == null
            ? '已$action $done 条消息'
            : '已$action $done/${messages.length} 条，$failure',
      );
    }
  }

  Widget get _myAvatar => ChatAvatar(
    chat,
    chat.me.name,
    chat.me.avatarUrl,
    userId: chat.me.id,
    size: 36,
  );
  Timeline get t => widget.timeline;
  ChatController get chat => widget.chat;
  bool away = false;
  Animation<double>? _entrance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (_entrance == animation) return;
    _entrance?.removeStatusListener(_routeStatus);
    _entrance = animation;
    _entrance?.addStatusListener(_routeStatus);
  }

  void _routeStatus(AnimationStatus status) {
    // Recheck visibility when the route finishes, even if no messages arrived.
    if (mounted &&
        (status == AnimationStatus.completed ||
            status == AnimationStatus.reverse)) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(_scroll);
    draft.addListener(() {
      if (draft.selection.isValid) _caret = draft.selection;
    });
    focus.addListener(() {
      if (focus.hasFocus) _closeTray();
    });
  }

  @override
  void dispose() {
    chat.conversationVisible(t, false);
    _entrance?.removeStatusListener(_routeStatus);
    scroll.dispose();
    draft.dispose();
    focus.dispose();
    super.dispose();
  }

  void _scroll() {
    if (!scroll.hasClients) return;
    final p = scroll.position;
    if (!_jumping &&
        p.extentAfter < 100 &&
        t.hasOlder &&
        !t.busyOlder &&
        !t.loading &&
        t.error == null) {
      chat.load(t, older: true);
    }
    final above = p.pixels > 32;
    if (above != away) setState(() => away = above);
    if (above) chat.markVisible(t, t.synced, false);
  }

  Future<void> _jumpToMention(Message item) async {
    if (_jumping) return;
    setState(() => _jumping = true);
    final duration = context.motion * .52;
    bool valid() =>
        mounted &&
        chat.active == t &&
        t.mentions.contains(item) &&
        item.seq > _dismissedThrough;
    int index() {
      if (!valid()) return -1;
      final items = t.messages;
      final i = items.indexWhere((m) => m.id == item.id);
      return i < 0 ? -1 : items.length + t.pending.length - i - 1;
    }

    try {
      while (valid() && t.hasOlder && index() < 0) {
        final before = t.showingLocal ? t.localOldest : t.oldest;
        if (before == null || before <= item.seq) break;
        await chat.load(t, older: true);
        if (!valid() ||
            t.error != null ||
            before == (t.showingLocal ? t.localOldest : t.oldest)) {
          break;
        }
      }
      if (!valid()) return;
      final found = await _messages.reveal(index, duration: duration);
      if (!valid()) return;
      if (!mounted) return;
      if (!found) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('暂时无法定位这条消息')));
        return;
      }
      setState(() {
        _highlight = item.id;
        _dismissedThrough = item.seq;
      });
    } finally {
      if (mounted) setState(() => _jumping = false);
    }
  }

  void _bottom() {
    if (scroll.hasClients) {
      if (context.motion == Duration.zero) {
        scroll.jumpTo(0);
        return;
      }
      scroll.animateTo(
        0,
        duration: context.motion * .44,
        curve: Curves.easeOutCubic,
      );
    }
  }

  bool _send(String text) {
    if (!chat.canSend(t)) return false;
    if (utf8.encode(text).length > 16384) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('消息超过 16 KiB，请分段发送')));
      return false;
    }
    chat.send(t, text);
    _bottom();
    return true;
  }

  void _friend(BuildContext source, Person p) =>
      UserDetails.show(source, chat, p);

  Widget _composerPanel() {
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final contents = !tray || chat.localOnly
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: emojiOpen
                ? SizedBox(
                    height: (height * .40).clamp(98.0, 312.0),
                    child: StickerPanel(
                      store: chat.stickers,
                      autoplay: chat.performance.autoplay,
                      insert: _insertEmoji,
                      backspace: () => _insertEmoji(''),
                      send: (sticker) {
                        if (!_acceptsFiles) return;
                        chat.sendSticker(t, sticker);
                        _bottom();
                      },
                      inform: chat.inform,
                    ),
                  )
                : AttachmentTray(media: _media, file: _attach),
          );
    if (context.motion == Duration.zero) return contents;
    return AnimatedSize(
      duration: context.feedbackTime,
      curve: Curves.easeOutCubic,
      child: contents,
    );
  }

  void _closeTray() {
    if (tray) setState(() => panel = _ComposerPanel.closed);
  }

  void _toggleTray() {
    focus.unfocus();
    setState(
      () => panel = panel == _ComposerPanel.attachments
          ? _ComposerPanel.closed
          : _ComposerPanel.attachments,
    );
  }

  TextSelection get _selection {
    final saved = _caret;
    return saved != null && saved.end <= draft.text.length
        ? saved
        : TextSelection.collapsed(offset: draft.text.length);
  }

  void _toggleEmoji() {
    if (emojiOpen) {
      _closeTray();
      draft.selection = _selection;
      focus.requestFocus();
    } else {
      focus.unfocus();
      setState(() => panel = _ComposerPanel.emoji);
    }
  }

  void _insertEmoji(String value) {
    final range = _selection;
    var start = range.start;
    if (value.isEmpty && range.isCollapsed) {
      if (start == 0) return;
      start -= draft.text.substring(0, start).characters.last.length;
    }
    t.draft = draft.text.replaceRange(start, range.end, value);
    draft.value = TextEditingValue(
      text: t.draft,
      selection: TextSelection.collapsed(offset: start + value.length),
    );
  }

  Future<void> _chooseFiles() async {
    final recipient = t;
    bool current() =>
        mounted &&
        t == recipient &&
        chat.active == recipient &&
        chat.canSend(recipient);
    try {
      final paths = await LocalFiles.chooseFiles();
      if (paths.isEmpty || !mounted || !current()) return;
      final original = await showPanel<bool>(
        context: context,
        builder: (_) => AttachmentConfirmation(recipient.room.title, paths),
      );
      if (original != null && current()) await _drop(paths, original);
    } catch (_) {
      if (!mounted || !current()) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法选择文件，请重试或直接拖入文件')));
    }
  }

  bool get _acceptsFiles =>
      !selecting &&
      widget.workspaceVisible &&
      chat.active == t &&
      chat.canSend(t) &&
      ModalRoute.isCurrentOf(context) == true &&
      (_entrance?.isCompleted ?? true);

  Future<bool> _pasteImages() async {
    if (!_acceptsFiles) return true;
    final recipient = t;
    try {
      return await pasteWindowsImages((paths) async {
        if (mounted && t == recipient && _acceptsFiles) {
          await _drop(paths, false);
        }
      });
    } catch (_) {
      if (mounted && t == recipient && _acceptsFiles) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取剪贴板图片，请重试或拖入图片')));
      }
      return true;
    }
  }

  Future<void> _drop(List<String> paths, bool original) async {
    final recipient = t;
    final controller = chat;
    bool current() =>
        mounted &&
        controller.active == recipient &&
        controller.canSend(recipient);
    if (await sendPaths(
          context,
          controller,
          recipient,
          paths,
          original,
          current: current,
        ) &&
        current()) {
      _bottom();
    }
  }

  Future<void> _media() async {
    _closeTray();
    final files = await Navigator.of(context, rootNavigator: true)
        .push<List<PendingFile>>(
          MaterialPageRoute(
            builder: (_) =>
                MediaPicker(t.room.title, autoplay: chat.performance.autoplay),
          ),
        );
    if (files == null) return;
    if (!mounted || !chat.canSend(t)) {
      for (final file in files) {
        await LocalFiles.release(file.path);
      }
      return;
    }
    chat.sendFiles(t, files);
    _bottom();
  }

  Future<void> _attach() async {
    _closeTray();
    PendingFile? selected;
    try {
      selected = LocalFiles.mobile
          ? await Navigator.of(context, rootNavigator: true).push<PendingFile>(
              MaterialPageRoute(builder: (_) => const DocumentPicker()),
            )
          : await LocalFiles.pick();
      final file = selected;
      if (!mounted || file == null || !chat.canSend(t)) return;
      final image = file.category == FileCategory.image;
      var original = false;
      final send = await showPanel<bool>(
        context: context,
        builder: (ctx) => PanelDialog(
          '发送附件',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('发送给 ${t.room.title}', style: ctx.ui.caption),
              const SizedBox(height: 12),
              if (file.category == FileCategory.file)
                FileCard(file.name, file.size)
              else
                Center(
                  child: MediaBubble(
                    video: false,
                    child: LocalMediaThumbnail(file, key: ObjectKey(file)),
                  ),
                ),
              if (image)
                StatefulBuilder(
                  builder: (_, update) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('原图上传'),
                    subtitle: const Text('默认压缩为 WebP'),
                    value: original,
                    onChanged: (v) => update(() => original = v!),
                  ),
                ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('确认发送'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || send != true || !chat.canSend(t)) return;
      final staged = await LocalFiles.prepare(
        File(file.path),
        file.name,
        compress: image && !original,
        thumbnail: file.thumbnail,
      );
      if (!mounted || !chat.canSend(t)) {
        await LocalFiles.release(staged.path);
        return;
      }
      chat.sendFile(t, staged);
      _bottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is ChatError ? e.message : '无法读取文件，请重新选择')),
        );
      }
    } finally {
      await LocalFiles.release(selected?.path);
    }
  }

  Future<void> _group(BuildContext source) async {
    final result = await showPanel<Person>(
      context: source,
      builder: (_) => GroupDialog(chat, t),
    );
    if (!mounted || result == null || chat.active != t) return;
    _mention(result);
  }

  void _mention(Person person, {TextRange? replace}) {
    if (!chat.canSend(t)) return;
    _closeTray();
    final text = draft.text;
    final range =
        replace ??
        (draft.selection.isValid
            ? draft.selection
            : TextRange.collapsed(text.length));
    final insert = '@${person.name} ';
    t.draft = text.replaceRange(range.start, range.end, insert);
    draft.value = TextEditingValue(
      text: t.draft,
      selection: TextSelection.collapsed(offset: range.start + insert.length),
    );
    focus.requestFocus();
  }

  Future<void> _changed(String text) async {
    if (text.trim().isNotEmpty) _closeTray();
    final before = t.draft;
    t.draft = text;
    final caret = draft.selection.extentOffset;
    if (picking ||
        caret <= 0 ||
        !draft.selection.isCollapsed ||
        text.length > before.length + 1 ||
        !'@＠'.contains(text[caret - 1]) ||
        !before.startsWith(text.substring(0, caret - 1)) ||
        !before.endsWith(text.substring(caret))) {
      return;
    }
    picking = true;
    final p = await showPanel<Person>(
      context: context,
      builder: (_) => MentionPicker(chat, t),
    );
    picking = false;
    if (!mounted || chat.active != t || draft.text != text) return;
    if (p != null) {
      _mention(
        p,
        replace: TextRange(start: caret - 1, end: caret),
      );
    } else {
      focus.requestFocus();
    }
  }

  Person _sender(Message m) {
    if (m.sender == chat.me.id) return chat.me;
    if (!t.room.group) return t.room.peer ?? Person(m.sender, t.room.title);
    return t.members.where((p) => p.id == m.sender).firstOrNull ??
        Person(m.sender, '成员 ${m.sender}');
  }

  Widget _list() {
    final chat = widget.chat;
    final t = widget.timeline;
    if (!t.initialized &&
        !t.showingLocal &&
        t.pending.isEmpty &&
        t.error == null) {
      return const Busy();
    }
    final items = t.messages;
    final mentions = Mentions(
      chat.me.name,
      t.room.group ? t.members.map((p) => p.name) : [t.room.title],
    );
    final count = items.length + t.pending.length;
    if (count == 0) {
      return EmptyView(
        !chat.canSend(t) ? '本机暂无聊天记录' : '还没有消息',
        icon: LucideIcons.messageCircle,
        hint: !chat.canSend(t) ? null : '发一条消息，开始聊天',
      );
    }
    return CustomScrollView(
      controller: scroll,
      reverse: true,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.only(top: 10, bottom: 20),
          sliver: SliverList.builder(
            key: _messages.rows,
            itemCount: count + (t.hasOlder ? 1 : 0),
            itemBuilder: (context, index) {
              final n = count - index - 1;
              if (n < 0) {
                if (!t.busyOlder && !t.loading && t.error == null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted &&
                        chat.active == t &&
                        scroll.hasClients &&
                        scroll.position.extentAfter < 160 &&
                        t.hasOlder &&
                        !_jumping &&
                        !t.loading &&
                        !t.busyOlder &&
                        t.error == null) {
                      chat.load(t, older: true);
                    }
                  });
                }
                return t.busyOlder
                    ? const Center(child: Busy())
                    : const SizedBox(height: 1);
              }
              return Padding(
                padding: const EdgeInsets.all(4),
                child: _message(context, items, n, mentions),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _message(
    BuildContext context,
    List<Message> items,
    int n,
    Mentions mentions,
  ) {
    if (n >= items.length) {
      final item = t.pending[n - items.length];
      return MessageRow(
        key: ValueKey(item.clientId),
        mentions: mentions,
        mine: true,
        avatar: _myAvatar,
        text: item.pendingText,
        name: chat.me.name,
        time: item.time,
        file: item.serverForward ? item.forward?.file : null,
        pending: item,
        cancel: () => chat.cancelUpload(item),
        retry: chat.localOnly ? null : () => chat.deliver(t, item),
        discard: () => chat.discard(t, item),
      );
    }
    final m = items[n];
    final last = n > 0 ? items[n - 1] : null;
    final day = last == null || !DateUtils.isSameDay(last.time, m.time);
    final person = _sender(m);
    if (m.recalled) {
      final actor = m.recalledBy == chat.me.id
          ? '你'
          : m.recalledBy == m.sender
          ? person.name
          : t.members.where((p) => p.id == m.recalledBy).firstOrNull?.name ??
                '群管理员';
      final who = m.recalledBy == m.sender
          ? '一条'
          : m.sender == chat.me.id
          ? '你的'
          : '${person.name}的';
      return RecallNotice(
        key: ValueKey(m.id),
        text: '$actor撤回了$who消息',
        time: m.time,
        showDay: day,
      );
    }
    final row = MessageRow(
      key: ValueKey(m.id),
      actions: MessageActions(chat, t, m, select: _toggleMessage),
      editedAt: m.editedAt,
      name: person.name,
      file: m.file,
      thumbnail: m.file != null && (m.file!.image || m.file!.video)
          ? Thumbnail(
              chat,
              t,
              m.file!,
              key: ValueKey(m.file!.id),
              messageId: m.id,
            )
          : null,
      open: () => openAttachment(
        context,
        chat,
        t,
        m.id,
        m.file!,
        showGrid: (gallery) {
          Navigator.of(gallery).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  GroupFiles(chat, t, initialCategory: FileCategory.image),
            ),
          );
        },
      ),
      mentions: mentions,
      avatar: m.sender == chat.me.id
          ? _myAvatar
          : PersonAvatar(
              chat,
              person,
              onMention: t.room.readOnly ? null : () => _mention(person),
            ),
      mine: m.sender == chat.me.id,
      text: m.text,
      time: m.time,
      showName:
          day ||
          last.recalled ||
          last.sender != m.sender ||
          m.time.difference(last.time).inMinutes > 5,
      showDay: day,
    );
    final selectable = SelectableMessageRow(
      key: ValueKey('select-${m.id}'),
      selecting: selecting,
      checked: _selected.containsKey(m.id),
      toggle: _batchBusy ? null : () => _toggleMessage(m),
      child: row,
    );
    if (_highlight != m.id) return selectable;
    return TweenAnimationBuilder<double>(
      key: ValueKey('mention-${m.id}'),
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 1500),
      onEnd: () {
        if (mounted && _highlight == m.id) {
          setState(() => _highlight = null);
        }
      },
      child: selectable,
      builder: (context, value, child) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: context.highlight.withValues(
            alpha: .29 * (MediaQuery.disableAnimationsOf(context) ? 1 : value),
          ),
        ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final room = t.room;
    _selected.removeWhere(
      (_, m) => t.latestVersion(m).recalled || m.seq < room.visibleFrom,
    );
    final seq = t.synced;
    final visible =
        widget.workspaceVisible &&
        ModalRoute.isCurrentOf(context) == true &&
        (_entrance?.isCompleted ?? true);
    chat.conversationVisible(t, visible);
    final reminders = t.mentions.items
        .where((m) => m.seq > _dismissedThrough)
        .toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || chat.active != t) return;
      chat.markVisible(
        t,
        seq,
        visible &&
            !away &&
            !t.loading &&
            t.initialized &&
            t.oldest != null &&
            ModalRoute.of(context)?.isCurrent == true,
      );
    });
    final windows = Theme.of(context).platform == TargetPlatform.windows;
    final content = PopScope(
      canPop: !selecting && (!tray || room.readOnly) && widget.onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          _cancelSelection();
        } else if (tray && !room.readOnly) {
          _closeTray();
        } else {
          widget.onBack?.call();
        }
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Row(
              children: [
                if (selecting)
                  ToolButton(
                    LucideIcons.x,
                    '取消多选',
                    _batchBusy ? null : _cancelSelection,
                  )
                else if (widget.leading != null)
                  widget.leading!
                else
                  const SizedBox(width: 14),
                const SizedBox(width: 4),
                PanelAnchor(
                  builder: (source) => InkWell(
                    onTap: room.group
                        ? () => _group(source)
                        : room.peer == null
                        ? null
                        : () => _friend(source, room.peer!),
                    borderRadius: BorderRadius.circular(11),
                    child: ChatAvatar.conversation(chat, room, size: 32),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    room.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.title,
                  ),
                ),
                if ((chat.localOnly || room.readOnly) &&
                    chat.repo.cache != null)
                  ToolButton(
                    LucideIcons.folderOpen,
                    '已缓存文件',
                    () => Navigator.of(context, rootNavigator: true).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GroupFiles(chat, t),
                      ),
                    ),
                  ),
                if (room.group) ...[
                  if (t.members.isNotEmpty)
                    Text('${t.members.length} 人', style: ui.caption),
                  PanelAnchor(
                    builder: (source) => ToolButton(
                      LucideIcons.usersRound,
                      '群聊信息',
                      () => _group(source),
                    ),
                  ),
                ] else if (room.peer != null)
                  PanelAnchor(
                    builder: (source) => ToolButton(
                      LucideIcons.contact,
                      '用户详情',
                      () => _friend(source, room.peer!),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          if (chat.error != null)
            ErrorLine(chat.error!, retry: () => chat.sync(full: true)),
          if (t.error != null)
            ErrorLine(t.error!, retry: () => chat.load(t, older: t.retryOlder)),
          Expanded(
            child: ConversationBody(
              child: ColoredBox(
                color: context.chatColor(ChatColor.background),
                child: SizedBox.expand(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 792),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          children: [
                            Expanded(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Listener(
                                    onPointerDown: (_) => _closeTray(),
                                    child: LayoutBuilder(
                                      builder: (context, bounds) =>
                                          MessageViewport(
                                            bounds.biggest,
                                            child: SelectionMarquee(
                                              enabled:
                                                  windows &&
                                                  selecting &&
                                                  !_batchBusy,
                                              onStart: () => _beforeDrag
                                                ..clear()
                                                ..addAll(_selected),
                                              onSelect: _selectArea,
                                              child: _list(),
                                            ),
                                          ),
                                    ),
                                  ),
                                  if (reminders.isNotEmpty)
                                    Positioned(
                                      top: 16,
                                      right: 0,
                                      child: MentionButton(
                                        count: reminders.length,
                                        loading: _jumping,
                                        jump:
                                            _jumping || t.loading || t.busyOlder
                                            ? null
                                            : () => _jumpToMention(
                                                reminders.first,
                                              ),
                                        close: () => setState(
                                          () => _dismissedThrough =
                                              reminders.last.seq,
                                        ),
                                      ),
                                    ),
                                  if (away)
                                    Positioned(
                                      bottom: 12,
                                      right: 6,
                                      child: IconButton.filledTonal(
                                        tooltip: '回到最新消息',
                                        onPressed: _bottom,
                                        icon: const Icon(
                                          LucideIcons.arrowDown,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (room.readOnly && !selecting)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      LucideIcons.lockKeyhole,
                                      color: ui.muted,
                                      size: 15,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '私聊已结束，仅可查看本机记录',
                                        style: ui.caption,
                                      ),
                                    ),
                                    if (room.peer != null && !chat.localOnly)
                                      PanelAnchor(
                                        builder: (source) => TextButton(
                                          onPressed: () =>
                                              _friend(source, room.peer!),
                                          child: const Text('重新申请'),
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            else if (selecting || !chat.localOnly)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: 14,
                                  top: 4,
                                ),
                                child: Stack(
                                  children: [
                                    if (!room.readOnly && !chat.localOnly)
                                      Visibility(
                                        maintainSize: true,
                                        maintainAnimation: true,
                                        maintainState: true,
                                        visible: !selecting,
                                        child: Composer(
                                          attach: windows
                                              ? _chooseFiles
                                              : _toggleTray,
                                          pasteImages: windows
                                              ? _pasteImages
                                              : null,
                                          expanded:
                                              panel ==
                                              _ComposerPanel.attachments,
                                          emojiOpen: emojiOpen,
                                          onEmoji: _toggleEmoji,
                                          controller: draft,
                                          focus: focus,
                                          onChanged: _changed,
                                          submit: _send,
                                          enterToSend:
                                              !Platform.isAndroid &&
                                              !Platform.isIOS,
                                        ),
                                      )
                                    else
                                      const SizedBox(
                                        height: 64,
                                        width: double.infinity,
                                      ),
                                    if (selecting)
                                      Positioned.fill(
                                        child: SelectionBar(
                                          count: _selected.length,
                                          busy: _batchBusy,
                                          cancel: _cancelSelection,
                                          forward:
                                              !chat.localOnly &&
                                                  _selected.values.every(
                                                    (m) =>
                                                        chat.forwardError(
                                                          t,
                                                          m,
                                                        ) ==
                                                        null,
                                                  )
                                              ? () => _batch(recall: false)
                                              : null,
                                          recall:
                                              chat.canSend(t) &&
                                                  _selected.values.every(
                                                    (m) => t.canRecall(
                                                      m,
                                                      chat.me.id,
                                                    ),
                                                  )
                                              ? () => _batch(recall: true)
                                              : null,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (!selecting && !room.readOnly) _composerPanel(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (!windows) return content;
    return WindowsFileDrop(
      recipient: room.title,
      enabled: _acceptsFiles,
      onDrop: _drop,
      child: content,
    );
  }
}
