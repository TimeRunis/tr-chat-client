import 'package:dio/dio.dart' show CancelToken;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/local_files.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/theme.dart';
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

class _ThumbnailState extends State<Thumbnail> {
  final token = CancelToken();
  ImageProvider? image;
  bool missing = false;
  bool localAttempt = false;
  Uri? localVideo;
  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_retryOnline);
    final preview = widget.chat.repo.sentPreview(widget.file);
    if (preview == null) {
      load();
    } else {
      image = MemoryImage(preview);
    }
  }

  void _retryOnline() {
    if (localAttempt &&
        !widget.chat.localOnly &&
        missing &&
        image == null &&
        localVideo == null &&
        widget.chat.repo.owns(widget.timeline)) {
      load();
    }
  }

  Future<void> load() async {
    localAttempt = widget.chat.localOnly;
    missing = false;
    try {
      final bytes = await widget.chat.thumbnail(
        widget.timeline,
        widget.file,
        token,
      );
      if (mounted) setState(() => image = MemoryImage(bytes));
    } on Exception {
      if (!mounted || !widget.chat.repo.owns(widget.timeline)) return;
      final cache = widget.chat.repo.cache;
      if (cache != null) {
        try {
          final source = await widget.chat.original(
            widget.timeline,
            widget.file,
            (_) {},
          );
          if (!mounted) return;
          if (widget.file.video) {
            localVideo = source.uri;
          } else {
            image = ResizeImage(
              FileImage(source),
              width: 480,
              allowUpscaling: false,
            );
          }
        } on Exception {
          if (!mounted) return;
        }
      } else if (widget.file.video) {
        final uri = widget.chat.repo.api.playback(widget.file).uri;
        if (uri.isScheme('file')) localVideo = uri;
      }
      setState(() => missing = true);
      _retryOnline();
    }
  }

  @override
  void dispose() {
    widget.chat.removeListener(_retryOnline);
    token.cancel();
    image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      widget.file.video ? LucideIcons.fileVideo : LucideIcons.image,
      size: 24,
      color: context.ui.muted,
    );
    final child = _content(context, icon);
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
    Widget placeholder(bool showName) => Container(
      width: 220,
      height: 136,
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
    return MediaBubble(
      video: widget.file.video,
      child: localVideo != null
          ? LocalVideoFrame(localVideo!, fallback: placeholder(true))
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
