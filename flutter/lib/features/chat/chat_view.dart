import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/windows_clipboard.dart';
import '../../application/windows_file_drop.dart';
import '../../data/chat_api.dart';
import '../../data/local_files.dart';
import '../../ui/file_card.dart';
import '../../ui/mention_button.dart';
import '../../ui/reply.dart';
import '../../ui/message_scroll.dart';
import '../../ui/message_selection.dart';
import '../../ui/media_bubble.dart';
import 'thumbnail.dart';
import 'image_gallery.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/conversation_transition.dart';
import '../../ui/chat_colors.dart';
import '../../ui/composer.dart';
import '../../ui/keyboard_panel.dart';
import '../../ui/transitions.dart';
import '../groups/group_dialog.dart';
import '../groups/group_files.dart';
import 'message_row.dart';
import 'message_actions.dart';
import 'forward_message.dart';
import 'x_post_dialog.dart';
import '../../ui/selection_bar.dart';
import 'media_picker.dart';
import 'sticker_panel.dart';
import 'document_picker.dart';
import 'attachment_confirmation.dart';
import 'mentions.dart';
import 'people.dart';
import 'chat_avatar.dart';

import '../../ui/feedback.dart';

class ChatView extends StatefulWidget {
  final ChatController chat;
  final Timeline timeline;
  final Widget? leading;
  final VoidCallback? onBack;
  final bool workspaceVisible;
  final double keyboardInset;
  const ChatView(
    this.chat,
    this.timeline, {
    super.key,
    this.leading,
    this.onBack,
    this.workspaceVisible = true,
    this.keyboardInset = 0,
  });
  @override
  State<ChatView> createState() => _ChatViewState();
}

enum _ComposerPanel { closed, attachments, emoji }

class _ChatViewState extends State<ChatView> {
  var _messages = GlobalKey<MessageListState>();
  final scroll = ScrollController(keepScrollOffset: false);
  int? _anchor;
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
    final list = _messages.currentState;
    if (list == null) return;
    for (final n in list.intersecting(area)) {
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
      if (!await showTrConfirm(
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
      showFeedback(
        context,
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
  late final int _initialNewestSeq;
  final _initialPendingIds = <String>{};
  final _animatedIds = <String>{};
  String? _entranceId;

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
    _initialNewestSeq =
        widget.timeline.displayedNewest ?? widget.timeline.room.latest;
    _initialPendingIds.addAll(
      widget.timeline.pending.map((item) => item.clientId),
    );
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

  void _page(bool newer) {
    if (_jumping ||
        t.busyOlder ||
        t.loading ||
        t.error != null ||
        chat.active != t) {
      return;
    }
    if (newer ? t.hasNewer : t.hasOlder) {
      chat.load(t, older: !newer, newer: newer);
    }
  }

  void _scroll() {
    if (!scroll.hasClients) return;
    final p = scroll.position;
    if (p.extentBefore < 120 && p.pixels < 0) {
      _page(true);
    } else if (p.extentAfter < 120 && p.pixels > 0) {
      _page(false);
    }
    final above = t.hasNewer || p.extentBefore > 32;
    if (above != away) setState(() => away = above);
    if (above) chat.markVisible(t, t.synced, false);
  }

  Future<void> _locate(BuildContext source, String id, int seq) async {
    if (!mounted || chat.active != t || _jumping) return;
    final route = ModalRoute.of(source);
    if (route == null || !route.isCurrent || route.isFirst) return;
    // Files, group details and previews can be stacked above the workspace.
    // Leave its nested chat navigator intact and wait for the exit animation.
    Navigator.of(source, rootNavigator: true).popUntil((r) => r.isFirst);
    await route.completed;
    if (!mounted || chat.active != t) return;
    await _jumpToMessage(id, seq);
  }

  Future<void> _jumpToMessage(String id, int seq, {Message? mention}) async {
    if (_jumping) return;
    setState(() {
      _jumping = true;
      _highlight = null;
    });
    bool valid() =>
        mounted &&
        chat.active == t &&
        chat.repo.owns(t) &&
        (mention == null ||
            (t.mentions.contains(mention) && seq > _dismissedThrough));
    try {
      final found = await chat.locate(t, id, seq, current: valid);
      if (!mounted || !valid()) return;
      if (!found) {
        final reason = t.isRecalled(id)
            ? '消息已撤回'
            : chat.localOnly || t.room.readOnly
            ? '本机没有这条消息的记录'
            : '暂时无法定位这条消息';
        showFeedback(context, reason);
        return;
      }
      setState(() {
        _messages = GlobalKey<MessageListState>();
        away = t.hasNewer || seq != t.displayedNewest || t.pending.isNotEmpty;
        // Keep the live edge pinned when the requested message is the last.
        _anchor = away ? seq : null;
        _highlight = id;
        if (mention != null) _dismissedThrough = seq;
      });
    } on ChatError catch (e) {
      if (mounted && valid()) {
        showFeedback(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _jumping = false);
    }
  }

  Future<void> _jumpToUnread() async {
    final seq = t.unreadJumpSeq;
    if (seq == null || _jumping) return;
    setState(() => _jumping = true);
    try {
      final target = await chat.locateAt(
        t,
        seq,
        current: () => mounted && chat.active == t && t.unreadJumpSeq == seq,
      );
      if (!mounted || chat.active != t || t.unreadJumpSeq != seq) return;
      if (target == null) {
        showFeedback(
          context,
          chat.localOnly || t.room.readOnly
              ? '本机没有第一条未读消息的记录'
              : '暂时无法定位第一条未读消息',
        );
        return;
      }
      setState(() {
        _messages = GlobalKey<MessageListState>();
        away = t.hasNewer || seq != t.displayedNewest || t.pending.isNotEmpty;
        _anchor = away ? seq : null;
        _highlight = target.id;
        t.dismissUnreadJump();
      });
    } on ChatError catch (e) {
      if (mounted && t.unreadJumpSeq == seq) showFeedback(context, e.message);
    } finally {
      if (mounted) setState(() => _jumping = false);
    }
  }

  void _bottom() {
    if (_anchor != null) {
      setState(() {
        t.showLatest();
        _anchor = null;
        _highlight = null;
        away = false;
        _messages = GlobalKey<MessageListState>();
      });
      return;
    }
    if (scroll.hasClients && scroll.offset != 0) {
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

  bool _canReply() {
    if (t.replying?.recalled == true) {
      showFeedback(context, '原消息已撤回，请先取消回复');
      return false;
    }
    return true;
  }

  bool _send(String text) {
    if (!chat.canSend(t) || !_canReply()) return false;
    if (utf8.encode(text).length > 16384) {
      showFeedback(context, '消息超过 16 KiB，请分段发送');
      return false;
    }
    chat.send(t, text);
    _bottom();
    return true;
  }

  void _friend(BuildContext source, Person p) =>
      UserDetails.show(source, chat, p);

  Widget _composerPanel() {
    if (chat.localOnly) return const SizedBox.shrink();
    return KeyboardPanel(
      keyboardInset: widget.keyboardInset,
      inputFocused: focus.hasFocus,
      showEmoji: emojiOpen,
      attachments: panel == _ComposerPanel.attachments
          ? AttachmentTray(media: _media, file: _attach, xPost: _xPost)
          : null,
      emoji: StickerPanel(
        store: chat.stickers,
        autoplay: chat.performance.autoplay,
        insert: _insertEmoji,
        backspace: () => _insertEmoji(''),
        send: (sticker) {
          if (!_acceptsFiles || !_canReply()) return;
          chat.sendSticker(t, sticker);
          _bottom();
        },
      ),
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

  bool get _acceptsFiles =>
      !selecting &&
      widget.workspaceVisible &&
      chat.active == t &&
      chat.canSend(t) &&
      ModalRoute.isCurrentOf(context) == true &&
      (_entrance?.isCompleted ?? true);

  Future<bool> _pasteFiles() async {
    if (!_acceptsFiles) return true;
    final recipient = t;
    try {
      return await pasteWindowsFiles((paths) async {
        if (mounted && t == recipient && _acceptsFiles) {
          await _confirmFiles(paths, false);
        }
      });
    } catch (_) {
      if (mounted && t == recipient && _acceptsFiles) {
        showFeedback(context, '无法读取剪贴板附件，请重试或拖入文件');
      }
      return true;
    }
  }

  bool _confirmingFiles = false;
  Future<void> _confirmFiles(
    List<String> paths,
    bool initialOriginal, {
    bool fromPicker = false,
  }) async {
    if (_confirmingFiles || paths.isEmpty || !_canReply()) return;
    final recipient = t;
    final controller = chat;
    bool current() =>
        mounted &&
        t == recipient &&
        controller.active == recipient &&
        controller.canSend(recipient);
    _confirmingFiles = true;
    try {
      final folders = fromPicker
          ? null
          : await Future.wait(paths.map(FileSystemEntity.isDirectory));
      final files = [
        for (var i = 0; i < paths.length; i++)
          if (folders == null || !folders[i]) paths[i],
      ];
      if (!mounted || !current() || !_acceptsFiles) return;
      if (files.length != paths.length) {
        showFeedback(context, '暂不支持发送文件夹，请选择文件');
      }
      if (files.isEmpty) return;
      final original = await showTrPanel<bool>(
        context: context,
        builder: (_) => AttachmentConfirmation(
          recipient.room.title,
          files,
          initialOriginal: initialOriginal,
        ),
      );
      if (original == null || !mounted || !current() || !_canReply()) return;
      if (await sendPaths(
            context,
            controller,
            recipient,
            files,
            original,
            current: current,
            fromComposer: true,
          ) &&
          current()) {
        _bottom();
      }
    } finally {
      _confirmingFiles = false;
    }
  }

  Future<void> _media() async {
    if (!_canReply()) return;
    _closeTray();
    if (Platform.isWindows) {
      final recipient = t;
      try {
        final paths = await LocalFiles.chooseMedia();
        if (paths.isEmpty || !mounted || !chat.canSend(recipient)) return;
        await _confirmFiles(paths, false, fromPicker: true);
      } catch (_) {
        if (mounted && chat.canSend(recipient)) {
          showFeedback(context, '无法选择图片或视频，请重试');
        }
      }
      return;
    }
    final files = await Navigator.of(context, rootNavigator: true)
        .push<List<PendingFile>>(
          MaterialPageRoute(
            builder: (_) =>
                MediaPicker(t.room.title, autoplay: chat.performance.autoplay),
          ),
        );
    if (files == null) return;
    if (!mounted || !chat.canSend(t) || !_canReply()) {
      for (final file in files) {
        await LocalFiles.release(file.path);
      }
      return;
    }
    chat.sendFiles(t, files);
    _bottom();
  }

  Future<void> _xPost() async {
    _closeTray();
    await showTrPanel<void>(
      context: context,
      builder: (_) => XPostDialog(chat, t),
    );
  }

  Future<void> _attach() async {
    if (!_canReply()) return;
    _closeTray();
    if (Theme.of(context).platform == TargetPlatform.windows) {
      final recipient = t;
      try {
        final paths = await LocalFiles.chooseFiles();
        if (paths.isNotEmpty &&
            mounted &&
            chat.canSend(recipient) &&
            _canReply()) {
          await _confirmFiles(paths, false, fromPicker: true);
        }
      } catch (_) {
        if (mounted && chat.canSend(recipient)) {
          showFeedback(context, '无法选择文件，请重试');
        }
      }
      return;
    }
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
      final send = await showTrPanel<bool>(
        context: context,
        builder: (ctx) => TrPanelDialog(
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
                  builder: (_, update) => OriginalUploadRow(
                    original,
                    (v) => update(() => original = v),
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
      if (!mounted || !chat.canSend(t) || !_canReply()) {
        await LocalFiles.release(staged.path);
        return;
      }
      chat.sendFile(t, staged);
      _bottom();
    } catch (e) {
      if (mounted) {
        showFeedback(context, e is ChatError ? e.message : '无法读取文件，请重新选择');
      }
    } finally {
      await LocalFiles.release(selected?.path);
    }
  }

  Future<void> _group(BuildContext source) async {
    final result = await showTrPanel<Person>(
      context: source,
      builder: (_) => GroupDialog(chat, t, openFiles: _openFiles),
    );
    if (!mounted || result == null || chat.active != t) return;
    _mention(result);
  }

  void _openFiles([FileCategory category = FileCategory.all]) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            GroupFiles(chat, t, initialCategory: category, locate: _locate),
      ),
    );
  }

  void _mention(Person person, {TextRange? replace}) {
    if (!t.room.group || !chat.canSend(t)) return;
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
    if (!t.room.group ||
        picking ||
        caret <= 0 ||
        !draft.selection.isCollapsed ||
        text.length > before.length + 1 ||
        !'@＠'.contains(text[caret - 1]) ||
        !before.startsWith(text.substring(0, caret - 1)) ||
        !before.endsWith(text.substring(caret))) {
      return;
    }
    picking = true;
    final p = await showTrPanel<Person>(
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

  Person _sender(String id) {
    if (id == chat.me.id) return chat.me;
    if (!t.room.group) return t.room.peer ?? Person(id, t.room.title);
    return t.members.where((p) => p.id == id).firstOrNull ??
        Person(id, '成员 $id');
  }

  void _reply(Message message) {
    if (!mounted || selecting || chat.active != t || !chat.canSend(t)) return;
    final current = t.latestVersion(message);
    if (current.recalled ||
        current.seq < t.room.visibleFrom ||
        current.roomId != t.room.id) {
      return;
    }
    setState(() {
      t.replying = ReplyPreview.fromMessage(current);
      panel = _ComposerPanel.closed;
    });
    focus.requestFocus();
  }

  Widget? _quote(ReplyPreview? value, {bool composing = false}) {
    final quote = t.resolveReply(value);
    if (quote == null) return null;
    return ReplyStrip(
      sender: quote.sender == chat.me.id ? '我' : _sender(quote.sender).name,
      preview: quote.preview,
      locate: quote.recalled ? null : () => _jumpToMessage(quote.id, quote.seq),
      cancel: composing ? () => setState(() => t.replying = null) : null,
    );
  }

  Widget _list() {
    final chat = widget.chat;
    final t = widget.timeline;
    final room = t.room;
    if (!t.initialized &&
        !t.hasNewer &&
        !t.showingLocal &&
        t.pending.isEmpty &&
        t.error == null) {
      return const TrBusy();
    }
    final items = t.messages;
    String? latestNewId;
    final canAnimateEntrance =
        widget.workspaceVisible &&
        ModalRoute.isCurrentOf(context) == true &&
        !_jumping &&
        _anchor == null &&
        !t.hasNewer;
    if (canAnimateEntrance &&
        t.pending.isNotEmpty &&
        !_initialPendingIds.contains(t.pending.last.clientId)) {
      latestNewId = t.pending.last.clientId;
    } else if (canAnimateEntrance) {
      final latest = items.lastOrNull;
      if (latest != null && latest.seq > _initialNewestSeq) {
        latestNewId = latest.id;
      }
    }
    if (latestNewId != null && !_animatedIds.contains(latestNewId)) {
      _animatedIds.add(latestNewId);
      _entranceId = latestNewId;
    }
    final mentions = t.room.group
        ? Mentions(chat.me.name, t.members.map((p) => p.name))
        : Mentions('', const []);
    final count = items.length + (t.hasNewer ? 0 : t.pending.length);
    if (count == 0) {
      return TrEmptyView(
        !chat.canSend(t) ? '本机暂无聊天记录' : '还没有消息',
        icon: LucideIcons.messageCircle,
        hint: !chat.canSend(t) ? null : '发一条消息，开始聊天',
      );
    }
    final anchor = _anchor == null
        ? -1
        : items.indexWhere((m) => m.seq == _anchor);
    final replyInset = !selecting && chat.canSend(t) && t.replying != null
        ? 56.0
        : 0.0;
    final composerInset = room.readOnly && !selecting
        ? 52.0
        : selecting
        ? 62.0
        : chat.localOnly
        ? 0.0
        : 82.0;
    final trayInset = emojiOpen
        ? (MediaQuery.sizeOf(context).height * .4).clamp(98.0, 312.0) + 14
        : panel == _ComposerPanel.attachments
        ? 122.0
        : 0.0;
    final bottomInset =
        replyInset + composerInset + widget.keyboardInset + trayInset;
    if (anchor < 0 && t.hasOlder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            scroll.hasClients &&
            scroll.position.extentAfter < 160 &&
            _anchor == null) {
          _page(false);
        }
      });
    }
    final list = MessageList(
      key: _messages,
      controller: scroll,
      count: count,
      anchorIndex: anchor < 0 ? null : anchor,
      bottomInset: bottomInset,
      older: t.busyOlder && t.retryOlder ? const Center(child: TrBusy()) : null,
      newer: t.busyOlder && t.retryNewer ? const Center(child: TrBusy()) : null,
      itemBuilder: (context, n) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: _message(context, items, n, mentions),
      ),
    );
    if (anchor < 0) return list;
    // A cache hit can consist of a single row. Even when there is not
    // enough content to scroll, a drag or wheel tick should page that way.
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent || !scroll.hasClients) return;
        final p = scroll.position;
        if (event.scrollDelta.dy > 0 && p.extentBefore == 0) _page(true);
        if (event.scrollDelta.dy < 0 && p.extentAfter == 0) _page(false);
      },
      child: NotificationListener<OverscrollNotification>(
        onNotification: (event) {
          if (event.depth == 0) _page(event.overscroll < 0);
          return false;
        },
        child: list,
      ),
    );
  }

  Widget _message(
    BuildContext context,
    List<Message> items,
    int n,
    Mentions mentions,
  ) {
    if (n >= items.length) {
      final position = n - items.length;
      final item = t.pending[position];
      final previous = position > 0 ? t.pending[position - 1] : null;
      final last = items.lastOrNull;
      final time = previous?.time ?? last?.time;
      final day = time == null || !DateUtils.isSameDay(time, item.time);
      return _withEntrance(
        item.clientId,
        MessageRow(
          key: ValueKey(item.clientId),
          mentions: mentions,
          mine: true,
          avatar: _myAvatar,
          text: item.pendingText,
          name: chat.me.name,
          time: item.time,
          showDay: day,
          showName:
              day ||
              (previous == null &&
                  (last!.recalled || last.sender != chat.me.id)) ||
              item.time.difference(time).inMinutes > 5,
          file: item.serverForward ? item.forward?.file : null,
          pending: item,
          quote: _quote(item.replyTo),
          cancel: () => chat.cancelUpload(item),
          retry: chat.localOnly ? null : () => chat.deliver(t, item),
          discard: () => chat.discard(t, item),
        ),
      );
    }
    final m = items[n];
    final last = n > 0 ? items[n - 1] : null;
    final day = last == null || !DateUtils.isSameDay(last.time, m.time);
    final person = _sender(m.sender);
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
      return _withEntrance(
        m.id,
        RecallNotice(
          key: ValueKey(m.id),
          text: '$actor撤回了$who消息',
          time: m.time,
          showDay: day,
        ),
      );
    }
    final row = MessageRow(
      key: ValueKey(m.id),
      actions: MessageActions(
        chat,
        t,
        m,
        select: _toggleMessage,
        reply: !selecting && chat.canSend(t) ? _reply : null,
      ),
      quote: _quote(m.replyTo),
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
        locate: _locate,
        showGrid: (_) => _openFiles(FileCategory.image),
      ),
      mentions: mentions,
      avatar: m.sender == chat.me.id
          ? _myAvatar
          : PersonAvatar(
              chat,
              person,
              onMention: !t.room.group || t.room.readOnly
                  ? null
                  : () => _mention(person),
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
    Widget result = selectable;
    if (_highlight == m.id) {
      result = TweenAnimationBuilder<double>(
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
              alpha:
                  .29 * (MediaQuery.disableAnimationsOf(context) ? 1 : value),
            ),
          ),
          child: child,
        ),
      );
    }
    return _withEntrance(m.id, result);
  }

  Widget _withEntrance(String id, Widget child) => _entranceId == id
      ? MessageEntrance(key: ValueKey('message-entrance-$id'), child: child)
      : child;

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
    final reminders = t.room.group
        ? t.mentions.items.where((m) => m.seq > _dismissedThrough).toList()
        : const <Message>[];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || chat.active != t) return;
      chat.markVisible(
        t,
        seq,
        visible &&
            !away &&
            (_anchor == null ||
                (scroll.hasClients && scroll.position.extentBefore <= 32)) &&
            !_jumping &&
            !t.hasNewer &&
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
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Row(
              children: [
                if (selecting)
                  TrToolButton(
                    LucideIcons.x,
                    '取消多选',
                    _batchBusy ? null : _cancelSelection,
                  )
                else if (widget.leading != null)
                  widget.leading!
                else
                  const SizedBox(width: 14),
                const SizedBox(width: 4),
                TrPanelAnchor(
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
                  child: TrText(
                    room.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.title,
                  ),
                ),
                if ((!room.group || chat.localOnly || room.readOnly) &&
                    chat.repo.cache != null)
                  TrToolButton(
                    LucideIcons.folderOpen,
                    chat.localOnly || room.readOnly ? '已缓存文件' : '私聊文件',
                    _openFiles,
                  ),
                if (room.group) ...[
                  if (t.members.isNotEmpty)
                    Text('${t.members.length} 人', style: ui.caption),
                  TrPanelAnchor(
                    builder: (source) => TrToolButton(
                      LucideIcons.usersRound,
                      '群聊信息',
                      () => _group(source),
                    ),
                  ),
                ] else if (room.peer != null)
                  TrPanelAnchor(
                    builder: (source) => TrToolButton(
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
            TrErrorLine(chat.error!, retry: () => chat.sync(full: true)),
          if (t.error != null)
            TrErrorLine(
              t.error!,
              retry: () =>
                  chat.load(t, older: t.retryOlder, newer: t.retryNewer),
            ),
          Expanded(
            child: ConversationBody(
              child: ColoredBox(
                color: context.chatColor(ChatColor.background),
                child: SizedBox.expand(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Stack(
                        fit: StackFit.expand,
                        children: [
                          Listener(
                            onPointerDown: (_) => _closeTray(),
                            child: LayoutBuilder(
                              builder: (context, bounds) => MessageViewport(
                                bounds.biggest,
                                child: SelectionMarquee(
                                  enabled: windows && selecting && !_batchBusy,
                                  controller: scroll,
                                  reverse: true,
                                  onStart: () => _beforeDrag
                                    ..clear()
                                    ..addAll(_selected),
                                  onSelect: _selectArea,
                                  child: _list(),
                                ),
                              ),
                            ),
                          ),
                          if (t.unreadJumpSeq != null || reminders.isNotEmpty)
                            Positioned(
                              top: 16,
                              right: 0,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (t.unreadJumpSeq != null) ...[
                                    UnreadButton(
                                      count: t.unreadJumpCount,
                                      loading: _jumping,
                                      jump: _jumping || t.loading || t.busyOlder
                                          ? null
                                          : _jumpToUnread,
                                      close: () =>
                                          setState(t.dismissUnreadJump),
                                    ),
                                    if (reminders.isNotEmpty)
                                      const SizedBox(height: 8),
                                  ],
                                  if (reminders.isNotEmpty)
                                    MentionButton(
                                      count: reminders.length,
                                      loading: _jumping,
                                      jump: _jumping || t.loading || t.busyOlder
                                          ? null
                                          : () => _jumpToMessage(
                                              reminders.first.id,
                                              reminders.first.seq,
                                              mention: reminders.first,
                                            ),
                                      close: () => setState(
                                        () => _dismissedThrough =
                                            reminders.last.seq,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          if (away)
                            Positioned(
                              bottom:
                                  94 +
                                  widget.keyboardInset +
                                  (!selecting &&
                                          chat.canSend(t) &&
                                          t.replying != null
                                      ? 56
                                      : 0) +
                                  (emojiOpen
                                      ? (MediaQuery.sizeOf(context).height * .4)
                                            .clamp(98.0, 312.0)
                                      : panel == _ComposerPanel.attachments
                                      ? 122
                                      : 0),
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
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!selecting && chat.canSend(t))
                              ?_quote(t.replying, composing: true),
                            if (room.readOnly && !selecting)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                  horizontal: 14,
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
                                      TrPanelAnchor(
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
                                  left: 14,
                                  right: 14,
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
                                              ? _attach
                                              : _toggleTray,
                                          pasteFiles: windows
                                              ? _pasteFiles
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
                    ],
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
      onDrop: _confirmFiles,
      child: content,
    );
  }
}
