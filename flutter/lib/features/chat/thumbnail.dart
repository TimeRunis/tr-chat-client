import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/local_files.dart';
import '../../data/local_thumbnail.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/transitions.dart';
import '../../ui/media_bubble.dart';
import '../../ui/video_viewer.dart';

/// The same local image is used for file confirmation, upload and retries.
class LocalMediaThumbnail extends StatefulWidget {
  const LocalMediaThumbnail(this.file, {super.key});
  final PendingFile file;
  @override
  State<LocalMediaThumbnail> createState() => _LocalMediaThumbnailState();
}

class _LocalMediaThumbnailState extends State<LocalMediaThumbnail> {
  @override
  void initState() {
    super.initState();
    if (widget.file.thumbnail == null) {
      widget.file.loadThumbnail().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.file.category == FileCategory.video;
    final placeholder = Container(
      width: 220,
      height: 136,
      color: context.ui.soft,
      alignment: Alignment.center,
      child: Icon(
        video ? LucideIcons.fileVideo : LucideIcons.image,
        color: context.ui.muted,
      ),
    );
    final bytes = widget.file.thumbnail;
    if (bytes == null) return placeholder;
    return Image.memory(
      bytes,
      fit: BoxFit.contain,
      semanticLabel: video ? '本地视频缩略图' : '本地图片缩略图',
      frameBuilder: (_, child, frame, _) => frame == null ? placeholder : child,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

class Thumbnail extends StatefulWidget {
  const Thumbnail(
    this.chat,
    this.timeline,
    this.file, {
    super.key,
    this.compact = false,
    this.messageId,
  });
  final String? messageId;
  final bool compact;
  final ChatController chat;
  final Timeline timeline;
  final Attachment file;
  @override
  State<Thumbnail> createState() => _ThumbnailState();
}

// A timeline belongs to one account and membership. Keep only recent layout
// hints, leaving the lifetime of decoded images to Flutter's ImageCache.
class _PreviewHistory {
  static final _histories = Expando<_PreviewHistory>();
  final _entries = <(String, bool, bool, bool), _PreviewFrame>{};
  int? _generation;

  static _PreviewFrame forFile(Thumbnail widget, bool playing) {
    final t = widget.timeline;
    final history = _histories[t] ??= _PreviewHistory();
    final file = widget.file;
    final generation = widget.chat.repo.cache?.mediaGeneration;
    if (history._generation != generation) {
      history._generation = generation;
      history._entries.clear();
    }
    final key = (file.id, file.isAnimated, playing, file.isInvalid);
    final entries = history._entries;
    final frame = entries.remove(key) ?? _PreviewFrame();
    entries[key] = frame;
    if (entries.length > 1024) entries.remove(entries.keys.first);
    return frame;
  }
}

class _PreviewFrame {
  Size? naturalSize;
  double? videoAspectRatio;
  WeakReference<ImageProvider>? _provider;
  ImageProvider? get provider => _provider?.target;

  void rememberVideo(double ratio) {
    naturalSize = null;
    videoAspectRatio = ratio;
  }

  void remember(ImageProvider image, {required bool reusable}) {
    // Listen only for the first decoded frame. Image uses this same stream,
    // so measuring does not require another file read or codec.
    final stream = image.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      videoAspectRatio = null;
      naturalSize = Size(
        info.image.width / info.scale,
        info.image.height / info.scale,
      );
      if (reusable) _provider = WeakReference(image);
      info.dispose();
      stream.removeListener(listener);
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }
}

class _ThumbnailState extends State<Thumbnail> {
  CancelToken? token;
  bool playing = false;
  late _PreviewFrame preview;
  ImageProvider? image;
  bool missing = false;
  bool localAttempt = false;
  Uri? localVideo;
  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_retryOnline);
    widget.chat.performance.addListener(_settings);
    _reset();
  }

  bool get autoplay =>
      widget.messageId != null &&
      widget.file.autoAnimate &&
      widget.chat.performance.autoplay;

  @override
  void didUpdateWidget(Thumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != widget.chat) {
      oldWidget.chat.removeListener(_retryOnline);
      oldWidget.chat.performance.removeListener(_settings);
      widget.chat.addListener(_retryOnline);
      widget.chat.performance.addListener(_settings);
    }
    if (oldWidget.chat != widget.chat ||
        oldWidget.timeline != widget.timeline ||
        oldWidget.file.id != widget.file.id ||
        oldWidget.file.isAnimated != widget.file.isAnimated ||
        oldWidget.file.isInvalid != widget.file.isInvalid ||
        oldWidget.file.isSticker != widget.file.isSticker ||
        autoplay != playing) {
      _reset();
    }
  }

  void _settings() {
    if (playing != autoplay) setState(_reset);
  }

  void _reset() {
    playing = autoplay;
    token?.cancel();
    preview = _PreviewHistory.forFile(widget, playing);
    image = widget.chat.repo.owns(widget.timeline) ? preview.provider : null;
    localVideo = null;
    missing = false;
    if (image == null) load();
  }

  void _retryOnline() {
    if (localAttempt &&
        widget.chat.canSend(widget.timeline) &&
        missing &&
        image == null &&
        localVideo == null) {
      load();
    }
  }

  Future<void> load() async {
    final request = token = CancelToken();
    final chat = widget.chat, file = widget.file, t = widget.timeline;
    localAttempt = chat.localOnly;
    missing = false;
    if (file.isSticker && file.isInvalid) return;
    if (playing) {
      try {
        final ImageProvider original;
        if (chat.repo.cache != null) {
          original = FileImage(
            await chat.original(t, file, (_) {}, background: true),
          );
        } else {
          final source = chat.repo.api.playback(file).uri;
          if (!source.isScheme('file')) throw const FormatException();
          original = FileImage(File.fromUri(source));
        }
        if (request.isCancelled || !mounted) return;
        final resized = ResizeImage(
          original,
          width: 480,
          allowUpscaling: false,
        );
        preview.remember(resized, reusable: true);
        setState(() => image = resized);
        return;
      } on Exception {
        if (request.isCancelled || !mounted) return;
      }
    }
    try {
      final bytes =
          chat.repo.sentPreview(file) ?? await chat.thumbnail(t, file, request);
      if (request.isCancelled || !mounted) return;
      final data = file.isAnimated ? await firstFrame(bytes) : bytes;
      if (!request.isCancelled && mounted) {
        final still = MemoryImage(data);
        // Retry a failed autoplay request next time instead of pinning a still.
        preview.remember(still, reusable: !playing);
        setState(() => image = still);
      }
    } on Exception {
      if (request.isCancelled || !mounted || !chat.repo.owns(t)) return;
      if (chat.repo.cache != null) {
        try {
          final source = await chat.repo.cache!.lookup(t.room, file);
          if (request.isCancelled || !mounted) return;
          if (source == null) {
            setState(() => missing = true);
            _retryOnline();
            return;
          }
          final still = file.isAnimated
              ? await localThumbnail(source, video: false)
              : null;
          if (request.isCancelled || !mounted) return;
          if (file.video) {
            localVideo = source.uri;
          } else if (still != null) {
            image = MemoryImage(still);
          } else if (!file.isAnimated) {
            image = ResizeImage(
              FileImage(source),
              width: 480,
              allowUpscaling: false,
            );
          }
        } on Exception {
          if (request.isCancelled || !mounted) return;
        }
      } else if (file.video) {
        final uri = chat.repo.api.playback(file).uri;
        if (uri.isScheme('file')) localVideo = uri;
      }
      if (image case final fallback?) {
        preview.remember(fallback, reusable: !playing);
      }
      setState(() => missing = true);
      _retryOnline();
    }
  }

  @override
  void dispose() {
    widget.chat.removeListener(_retryOnline);
    widget.chat.performance.removeListener(_settings);
    token?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      widget.file.video ? LucideIcons.fileVideo : LucideIcons.image,
      size: 24,
      color: context.ui.muted,
    );
    final content = _content(context, icon);
    final child =
        !widget.compact ||
            !widget.file.isAnimated ||
            widget.file.isSticker ||
            widget.messageId == null
        ? content
        : Stack(
            fit: StackFit.expand,
            children: [
              content,
              Positioned(
                right: 5,
                bottom: 5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    child: Text(
                      '动图',
                      style: TextStyle(fontSize: 10, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          );
    if (widget.messageId == null) return child;
    return FlyingThumbnail(
      tag: (widget.timeline, widget.messageId, widget.compact),
      radius: widget.compact ? 9 : 16,
      expand: widget.file.video,
      preview: ColoredBox(
        color: widget.file.video ? Colors.black : context.ui.soft,
        child: image == null
            ? icon
            : Image(
                image: image!,
                fit: widget.file.video ? BoxFit.contain : BoxFit.cover,
                errorBuilder: (_, _, _) => icon,
              ),
      ),
      child: child,
    );
  }

  Widget _content(BuildContext context, Widget icon) {
    if (widget.file.isSticker) {
      if (widget.file.isInvalid) {
        return Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text('表情已失效', style: context.ui.caption),
        );
      }
      final sticker = image == null
          ? missing
                ? icon
                : const Center(
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  )
          : Image(
              image: image!,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => icon,
            );
      return widget.compact
          ? sticker
          : SizedBox.square(
              dimension: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: sticker,
              ),
            );
    }
    if (widget.compact) {
      if (localVideo case final Uri uri) {
        return LocalVideoFrame(uri, fallback: icon);
      }
      return image == null
          ? icon
          : Image(
              image: image!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => icon,
            );
    }
    Widget placeholder(bool showName) {
      final content = Container(
        color: context.ui.soft,
        padding: const EdgeInsets.all(10),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (!widget.file.video) icon,
            if (showName)
              Align(
                alignment: Alignment.bottomCenter,
                child: Text(
                  widget.file.name,
                  style: context.ui.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      );
      if (preview.videoAspectRatio case final ratio?) {
        return AspectRatio(aspectRatio: ratio, child: content);
      }
      final natural = preview.naturalSize;
      if (natural == null) {
        return SizedBox(width: 220, height: 136, child: content);
      }
      // Match RenderImage under the current viewport, including after resize.
      return LayoutBuilder(
        builder: (_, bounds) => SizedBox.fromSize(
          size: bounds.constrainSizeAndAttemptToPreserveAspectRatio(natural),
          child: content,
        ),
      );
    }

    return MediaBubble(
      video: widget.file.video,
      child: localVideo != null
          ? LocalVideoFrame(
              localVideo!,
              key: ValueKey(localVideo),
              fallback: placeholder(true),
              onAspectRatio: preview.rememberVideo,
            )
          : image == null
          ? placeholder(missing)
          : Image(
              image: image!,
              fit: BoxFit.contain,
              frameBuilder: (_, child, frame, _) =>
                  frame == null ? placeholder(false) : child,
              errorBuilder: (_, _, _) => placeholder(true),
            ),
    );
  }
}
