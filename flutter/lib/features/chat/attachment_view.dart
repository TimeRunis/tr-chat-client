import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/attachment_cache.dart';
import '../../data/chat_api.dart';
import '../../data/local_files.dart';
import '../../data/playback_stream.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/file_card.dart';
import '../../ui/media_loading.dart';
import '../../ui/theme.dart';
import '../../ui/video_viewer.dart';
import '../../ui/zoom_image.dart';

class AttachmentView extends StatefulWidget {
  const AttachmentView(
    this.chat,
    this.timeline,
    this.file, {
    super.key,
    this.onZoom,
    this.heroTag,
    this.messageId,
    this.downloadOnly = false,
    this.previewOnly = false,
    this.onPreviewStatus,
  });
  final ValueChanged<bool>? onZoom;
  final ValueChanged<bool>? onPreviewStatus;
  final Object? heroTag;
  final String? messageId;
  final bool downloadOnly, previewOnly;
  final ChatController chat;
  final Timeline timeline;
  final Attachment file;
  @override
  State<AttachmentView> createState() => AttachmentViewState();
}

class AttachmentViewState extends State<AttachmentView> {
  CancelToken? token;
  File? local;
  Uint8List? preview;
  double progress = 0;
  String? error;
  bool saving = false, fullscreen = false, expired = false;
  Attachment get file => widget.file;
  bool get streaming => file.video && !widget.downloadOnly;
  bool get persistent => widget.chat.repo.cache != null;
  ({Uri uri, Map<String, String> headers})? playback;
  PlaybackStream? stream;
  int attempt = 0;
  bool get recalled =>
      widget.messageId != null && widget.timeline.isRecalled(widget.messageId!);
  @override
  void initState() {
    super.initState();
    expired = recalled || !widget.chat.repo.owns(widget.timeline);
    if (expired) return;
    widget.chat.addListener(check);
    if (streaming) {
      play();
    } else {
      fetch();
    }
  }

  @override
  void didUpdateWidget(AttachmentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!expired &&
        local == null &&
        oldWidget.previewOnly &&
        !widget.previewOnly) {
      token?.cancel();
      fetch();
    }
  }

  Future<void> play() async {
    stream?.close();
    stream = null;
    if (playback != null || error != null) {
      setState(() {
        playback = null;
        error = null;
      });
    }
    final cache = widget.chat.repo.cache;
    final room = widget.timeline.room;
    File? cached;
    try {
      cached = await cache?.lookup(room, file);
    } on Exception {
      if (!mounted || expired) return;
    }
    if (!mounted || expired || !widget.chat.repo.owns(widget.timeline)) return;
    if (cached == null &&
        (file.isInvalid ||
            widget.chat.localOnly ||
            widget.timeline.room.readOnly)) {
      setState(
        () => error = file.isInvalid
            ? AttachmentCache.invalid.message
            : widget.timeline.room.readOnly
            ? AttachmentCache.unavailable.message
            : AttachmentCache.uncached.message,
      );
      return;
    }
    if (cached == null) unawaited(cache?.warm(room, file));
    var source = cached == null
        ? widget.chat.repo.api.playback(file)
        : (uri: cached.uri, headers: const <String, String>{});
    if (!source.uri.isScheme('file')) {
      final proxy = widget.chat.repo.api.proxy;
      try {
        final relay = await PlaybackStream.open(
          source.uri,
          source.headers,
          proxy: proxy,
          ignoreCertificate: widget.chat.repo.api.ignoreCertificate,
        );
        if (!mounted || expired || !widget.chat.repo.owns(widget.timeline)) {
          relay.close();
          return;
        }
        stream = relay;
        source = (uri: relay.uri, headers: const <String, String>{});
      } on SocketException {
        // The native player cannot enforce the app's redirect rules. If the
        // loopback relay is unavailable, let the cache finish the transfer.
        try {
          if (cache == null) throw const ChatError('无法启动视频播放，请重试');
          final original = await widget.chat.original(
            widget.timeline,
            file,
            (_) {},
          );
          source = (uri: original.uri, headers: const <String, String>{});
        } on Exception {
          if (mounted && !expired) setState(() => error = '无法加载视频，请重试');
          return;
        }
      }
    }
    if (!mounted || expired) return;
    setState(() {
      error = null;
      attempt++;
      playback = source;
    });
  }

  void check() {
    if (expired || (widget.chat.repo.owns(widget.timeline) && !recalled)) {
      return;
    }
    expired = true;
    stream?.close();
    token?.cancel();
    final old = local;
    local = null;
    fullscreen = false;
    if (old != null) unawaited(clean(old));
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    stream?.close();
    widget.chat.removeListener(check);
    token?.cancel();
    if (local != null) unawaited(clean(local!));
    super.dispose();
  }

  Future<void> clean(File target) async {
    await WidgetsBinding.instance.endOfFrame;
    if (file.image) await FileImage(target).evict();
    if (!persistent) await LocalFiles.removeTemporary(target);
  }

  Future<void> fetch() async {
    final cancel = token = CancelToken();
    setState(() {
      error = null;
      progress = 0;
    });
    File? target;
    try {
      void update(double v) {
        if (widget.onZoom == null &&
            mounted &&
            !cancel.isCancelled &&
            (v - progress >= .01 || v == 1)) {
          setState(() => progress = v);
        }
      }

      if (widget.previewOnly) {
        final cached = await widget.chat.repo.cache?.lookup(
          widget.timeline.room,
          file,
        );
        if (!mounted || cancel.isCancelled || expired) return;
        widget.onPreviewStatus?.call(cached == null);
        if (cached != null) {
          setState(() => local = cached);
          return;
        }
        final bytes =
            widget.chat.repo.sentPreview(file) ??
            await widget.chat.thumbnail(widget.timeline, file, cancel);
        if (mounted && !cancel.isCancelled) setState(() => preview = bytes);
        return;
      }
      if (persistent) {
        target = await widget.chat.original(widget.timeline, file, update);
      } else {
        target = await LocalFiles.temporary(file.name);
        if (cancel.isCancelled) return;
        await widget.chat.download(
          widget.timeline,
          file,
          target,
          cancel,
          update,
        );
      }
      if (!mounted || cancel.isCancelled) return;
      setState(() => local = target);
      if (widget.downloadOnly || !file.image) await save();
    } catch (e) {
      if (mounted && !cancel.isCancelled) {
        setState(() => error = e is ChatError ? e.message : '无法下载文件，请检查本机剩余空间');
      }
    } finally {
      if (target != null && local != target) await clean(target);
    }
  }

  Future<void> save() async {
    if (saving || expired) return;
    if (streaming || (widget.previewOnly && local == null)) {
      setState(() => saving = true);
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => AttachmentView(
            widget.chat,
            widget.timeline,
            file,
            messageId: widget.messageId,
            downloadOnly: true,
          ),
        ),
      );
      if (mounted) {
        setState(() => saving = false);
        if (widget.previewOnly && persistent && !expired) {
          token?.cancel();
          await fetch();
        }
      }
      return;
    }
    if (local == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请等待原图加载完成')));
      return;
    }
    setState(() => saving = true);
    try {
      if (await LocalFiles.save(local!, file.name) && mounted && !expired) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('文件已保存')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请选择其他位置')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget fallback(String title) => EmptyView(
    title,
    icon: LucideIcons.file,
    hint: '${file.name} · ${readableSize(file.size)}',
    action: FilledButton.icon(
      onPressed: saving ? null : save,
      icon: const Icon(LucideIcons.download, size: 18),
      label: const Text('另存为'),
    ),
  );

  Widget body() {
    if (expired) return EmptyView(recalled ? '消息已撤回' : '当前会话已失效');
    if (streaming) {
      final source = playback;
      if (error != null) {
        return EmptyView(
          error!,
          action: TextButton(onPressed: play, child: const Text('重试')),
        );
      }
      if (source == null) return const MediaLoading();
      return VideoViewer(
        key: ValueKey(attempt),
        source: source.uri,
        headers: source.headers,
        received: stream == null ? null : () => stream?.received ?? 0,
        title: file.name,
        save: saving ? null : save,
        fullscreen: fullscreen,
        covered: saving,
        onFullscreen: (v) => setState(() => fullscreen = v),
        fallback: EmptyView(
          '视频暂时无法播放',
          hint: '请检查连接或将原件保存到本机',
          icon: LucideIcons.videoOff,
          action: Wrap(
            children: [
              TextButton(onPressed: play, child: const Text('重新播放')),
              TextButton(onPressed: save, child: const Text('另存为')),
            ],
          ),
        ),
      );
    }
    if (error != null) {
      return EmptyView(
        error!,
        icon: LucideIcons.circleAlert,
        action: TextButton(onPressed: fetch, child: const Text('重新下载')),
      );
    }
    if (local == null && preview == null) {
      if (widget.onZoom != null) return const MediaLoading();
      return EmptyView(
        '正在下载 · ${(progress * 100).toInt()}%',
        hint: readableSize(file.size),
        action: SizedBox(
          width: 240,
          child: Column(
            children: [
              LinearProgressIndicator(value: progress),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(persistent ? '后台缓存' : '取消下载'),
              ),
            ],
          ),
        ),
      );
    }
    if (file.image && widget.onZoom != null) {
      final viewer = ZoomImage(
        onZoom: widget.onZoom!,
        onBackgroundTap: () => Navigator.of(context).maybePop(),
        pageWithWheel: Theme.of(context).platform == TargetPlatform.windows,
        child: Image(
          image: local != null ? FileImage(local!) : MemoryImage(preview!),
          gaplessPlayback: true,
          fit: BoxFit.contain,
          frameBuilder: (_, child, frame, _) =>
              frame == null ? const MediaLoading() : child,
          errorBuilder: (_, _, _) => fallback('无法预览此图片'),
        ),
      );
      if (!widget.previewOnly && local == null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            viewer,
            const IgnorePointer(child: MediaLoading()),
          ],
        );
      }
      return viewer;
    }
    return fallback('文件已下载');
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onZoom != null) return body();
    final playing = streaming && !expired;
    final page = PopScope(
      canPop: !fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && fullscreen) setState(() => fullscreen = false);
      },
      child: Scaffold(
        backgroundColor: playing ? Colors.black : context.ui.canvas,
        appBar: playing
            ? null
            : AppBar(
                backgroundColor: context.ui.canvas,
                title: Text(
                  expired ? '附件不可用' : file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.ui.title,
                ),
                actions: [
                  if (local != null && !expired)
                    ToolButton(
                      LucideIcons.download,
                      '另存为',
                      saving ? null : save,
                    ),
                ],
              ),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              body(),
              if (playing && widget.heroTag != null)
                IgnorePointer(
                  child: Hero(
                    curve: Curves.easeOutCubic,
                    tag: widget.heroTag!,
                    child: const SizedBox.expand(),
                  ),
                ),
              if (playing && error != null)
                Align(alignment: Alignment.topLeft, child: const BackButton()),
            ],
          ),
        ),
      ),
    );
    return playing
        ? AnnotatedRegion(
            value: SystemUiOverlayStyle.light,
            child: Theme(data: const Palette(true).theme, child: page),
          )
        : page;
  }
}
