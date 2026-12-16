import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/chat_controller.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/file_card.dart';
import '../../ui/theme.dart';
import '../../ui/transitions.dart';
import '../../ui/motion.dart';
import 'attachment_view.dart';
import 'thumbnail.dart';

typedef GalleryPhoto = ({String messageId, Attachment file});

void openAttachment(
  BuildContext context,
  ChatController chat,
  Timeline timeline,
  String messageId,
  Attachment file, {
  required ValueChanged<BuildContext> showGrid,
  List<GroupFile>? files,
}) {
  if (timeline.isRecalled(messageId) || !chat.repo.owns(timeline)) return;
  if (!file.image && !file.video) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AttachmentView(chat, timeline, file, messageId: messageId),
      ),
    );
    return;
  }
  final photos = <GalleryPhoto>[
    if (file.image && files != null)
      for (final item in files)
        if (item.file.image) (messageId: item.messageId, file: item.file),
    if (file.image && files == null)
      for (final m in timeline.messages)
        if (m.file?.image == true) (messageId: m.id, file: m.file!),
  ];
  final index = photos.indexWhere((p) => p.messageId == messageId);
  if (file.image && index < 0) return;
  final duration = context.motion;
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      transitionsBuilder: fadePage,
      pageBuilder: (_, _, _) => file.video
          ? AttachmentView(
              chat,
              timeline,
              file,
              messageId: messageId,
              heroTag: (timeline, messageId, files != null),
            )
          : ImageGallery(
              chat,
              timeline,
              photos,
              initialIndex: index,
              fromFiles: files != null,
              showGrid: showGrid,
            ),
    ),
  );
}

class ImageGallery extends StatefulWidget {
  const ImageGallery(
    this.chat,
    this.timeline,
    this.photos, {
    super.key,
    required this.initialIndex,
    required this.fromFiles,
    required this.showGrid,
  });
  final List<GalleryPhoto> photos;
  final int initialIndex;
  final bool fromFiles;
  final ValueChanged<BuildContext> showGrid;
  final ChatController chat;
  final Timeline timeline;
  @override
  State<ImageGallery> createState() => _ImageGalleryState();
}

class _ImageGalleryState extends State<ImageGallery> {
  late final photos = [...widget.photos];
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  late final strip = ScrollController(initialScrollOffset: index * 60.0);
  final keys = <String, GlobalKey<AttachmentViewState>>{};
  bool zoomed = false, hidden = false;
  final originals = <String>{};
  final uncached = <String>{};
  bool preview(GalleryPhoto photo) =>
      photo.file.previewOnly && !originals.contains(photo.messageId);
  late int recallCount;
  @override
  void initState() {
    super.initState();
    recallCount = widget.timeline.recallCount;
    _removeRecalled();
    widget.chat.addListener(check);
  }

  void _removeRecalled() {
    if (photos.isEmpty) return;
    final selected = photos[index];
    photos.removeWhere((photo) => widget.timeline.isRecalled(photo.messageId));
    if (photos.isNotEmpty) {
      final position = photos.indexOf(selected);
      index = position < 0 ? index.clamp(0, photos.length - 1) : position;
      if (position < 0) zoomed = false;
    }
  }

  void check() {
    if (!widget.chat.repo.owns(widget.timeline)) {
      setState(photos.clear);
      return;
    }
    if (recallCount == widget.timeline.recallCount) return;
    recallCount = widget.timeline.recallCount;
    if (!photos.any((p) => widget.timeline.isRecalled(p.messageId))) return;
    setState(_removeRecalled);
    if (photos.isNotEmpty && pages.hasClients) {
      pages.jumpToPage(index);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && photos.isNotEmpty) center();
      });
    }
  }

  void center() {
    if (!strip.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      strip.jumpTo(index * 60.0);
      return;
    }
    strip.animateTo(
      index * 60.0,
      duration: context.feedbackTime,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    widget.chat.removeListener(check);
    strip.dispose();
    pages.dispose();
    super.dispose();
  }

  Widget thumbnails() => Container(
    height: 74,
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.black87],
      ),
    ),
    child: LayoutBuilder(
      builder: (_, box) => ListView.builder(
        controller: strip,
        scrollDirection: Axis.horizontal,
        itemCount: photos.length,
        itemExtent: 60,
        padding: EdgeInsets.symmetric(
          vertical: 10,
          horizontal: (box.maxWidth - 60).clamp(0, double.infinity) / 2,
        ),
        itemBuilder: (context, i) => GestureDetector(
          onTap: () {
            pages.jumpToPage(i);
            center();
          },
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: i == index ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: HeroMode(
              enabled: i == index && !hidden,
              child: Hero(
                curve: Curves.easeOutCubic,
                tag: (widget.timeline, photos[i].messageId, widget.fromFiles),
                placeholderBuilder: (_, size, child) => SizedBox.fromSize(
                  size: size,
                  child: Opacity(opacity: 0, child: child),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Thumbnail(
                    widget.chat,
                    widget.timeline,
                    photos[i].file,
                    compact: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  bool get expired => photos.isEmpty || !widget.chat.repo.owns(widget.timeline);

  @override
  Widget build(BuildContext context) => Theme(
    data: const Palette(true).theme,
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: expired ? AppBar(backgroundColor: Colors.black) : null,
      body: expired
          ? EmptyView(
              widget.chat.repo.owns(widget.timeline) ? '消息已撤回' : '当前会话已失效',
            )
          : SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: () => setState(() => hidden = !hidden),
                    child: PageView.builder(
                      controller: pages,
                      itemCount: photos.length,
                      physics: zoomed
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      onPageChanged: (i) {
                        setState(() {
                          index = i;
                          zoomed = false;
                        });
                        center();
                      },
                      itemBuilder: (_, i) {
                        final photo = photos[i];
                        final id = photo.messageId;
                        return AttachmentView(
                          widget.chat,
                          widget.timeline,
                          photo.file,
                          messageId: id,
                          previewOnly: preview(photo),
                          onPreviewStatus: (missing) {
                            if (!mounted) return;
                            setState(() {
                              if (missing) {
                                uncached.add(id);
                              } else {
                                uncached.remove(id);
                                originals.add(id);
                              }
                            });
                          },
                          key: keys.putIfAbsent(
                            id,
                            () => GlobalKey<AttachmentViewState>(),
                          ),
                          onZoom: (yes) {
                            if (mounted &&
                                !expired &&
                                photos[index].messageId == id) {
                              setState(() => zoomed = yes);
                            }
                          },
                        );
                      },
                    ),
                  ),
                  if (!hidden)
                    Align(
                      alignment: Alignment.topCenter,
                      child: ColoredBox(
                        color: Colors.black54,
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: '关闭',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(LucideIcons.x),
                            ),
                            Expanded(
                              child: Text(
                                '${index + 1} / ${photos.length}',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                            IconButton(
                              tooltip: '图片网格',
                              onPressed: () => widget.showGrid(context),
                              icon: const Icon(LucideIcons.layoutGrid),
                            ),
                            IconButton(
                              tooltip: '另存为',
                              onPressed: () => keys[photos[index].messageId]
                                  ?.currentState
                                  ?.save(),
                              icon: const Icon(LucideIcons.download),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: IgnorePointer(
                      ignoring: hidden,
                      child: AnimatedOpacity(
                        opacity: hidden ? 0 : 1,
                        duration: context.feedbackTime,
                        curve: Curves.easeOutCubic,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (preview(photos[index]) &&
                                uncached.contains(photos[index].messageId))
                              FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(
                                    alpha: .18,
                                  ),
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white30),
                                ),
                                onPressed: () => setState(
                                  () => originals.add(photos[index].messageId),
                                ),
                                icon: const Icon(LucideIcons.scan, size: 16),
                                label: Text(
                                  '显示原图  ${readableSize(photos[index].file.size)}',
                                ),
                              ),
                            thumbnails(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    ),
  );
}
