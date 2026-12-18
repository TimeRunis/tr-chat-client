import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_cache.dart';
import '../../domain/downloads.dart';
import '../../domain/file_size.dart';
import '../../ui/controls.dart';
import '../../ui/conversation_transition.dart';
import '../../ui/file_list_row.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';

Future<void> showDownloads(
  BuildContext context,
  AttachmentCache cache,
  BuildContext? source,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final box = source?.findRenderObject() as RenderBox?;
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final origin = box == null
      ? Rect.fromCenter(
          center: Offset(overlay.size.width / 2, 0),
          width: 48,
          height: 40,
        )
      : box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  final duration = context.motion;
  final route = PageRouteBuilder<void>(
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (_, _, _) =>
        DownloadsPage(cache, tag: duration == Duration.zero ? null : source),
    transitionsBuilder: (_, animation, _, child) => ConversationReveal(
      origin: origin,
      progress: animation.value,
      closing: animation.status == AnimationStatus.reverse,
      child: child,
    ),
  );
  navigator.push(route);
  await route.completed;
}

class DownloadShortcut extends StatelessWidget {
  const DownloadShortcut(this.queue, this.onOpen, {super.key});
  final Downloads queue;
  final ValueChanged<BuildContext> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: queue,
    builder: (context, _) {
      if (queue.isEmpty) return const SizedBox.shrink();
      final summary = queue.summary;
      final color = context.highlight;
      return PanelAnchor(
        builder: (source) => IconButton(
          tooltip: '查看下载进度',
          onPressed: () => onOpen(source),
          icon: SizedBox.square(
            dimension: 22,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    value: summary.fraction,
                    color: color,
                    backgroundColor: color.withValues(alpha: .22),
                    strokeWidth: 2,
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Icon(
                  summary.active + summary.waiting == 0
                      ? LucideIcons.pause
                      : LucideIcons.arrowDown,
                  size: 14,
                  color: color,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class DownloadsPage extends StatelessWidget {
  const DownloadsPage(this.cache, {super.key, this.tag});
  final AttachmentCache cache;
  final Object? tag;
  Downloads get queue => cache.downloads;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(LucideIcons.download, size: 20, color: context.accent);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.ui.canvas,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tag == null)
              icon
            else
              Hero(
                tag: tag!,
                curve: Curves.easeOutCubic,
                createRectTween: (a, b) => RectTween(begin: a, end: b),
                flightShuttleBuilder: (_, _, _, _, _) => Center(child: icon),
                child: icon,
              ),
            const SizedBox(width: 8),
            Text('下载', style: context.ui.title),
          ],
        ),
        actions: [
          ListenableBuilder(
            listenable: queue,
            builder: (context, _) {
              if (queue.isEmpty) return const SizedBox.shrink();
              return PopupMenuButton<DownloadAction>(
                tooltip: '管理下载',
                icon: const Icon(LucideIcons.ellipsis),
                onSelected: (action) async {
                  if (action == DownloadAction.cancel &&
                      !await confirm(
                        context,
                        '取消全部下载？',
                        '将移除所有下载任务，已缓存的内容会保留。',
                        '取消全部',
                      )) {
                    return;
                  }
                  if (context.mounted) queue.manage(action);
                },
                itemBuilder: (_) => [
                  if (queue.active.isNotEmpty || queue.waiting.isNotEmpty)
                    const PopupMenuItem(
                      value: DownloadAction.pause,
                      child: Text('全部暂停'),
                    ),
                  if (queue.paused.isNotEmpty)
                    const PopupMenuItem(
                      value: DownloadAction.resume,
                      child: Text('全部继续'),
                    ),
                  const PopupMenuItem(
                    value: DownloadAction.cancel,
                    child: Text('全部取消'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListenableBuilder(
              listenable: queue,
              builder: (context, _) {
                if (queue.isEmpty) {
                  return const EmptyView('暂无下载任务', icon: LucideIcons.download);
                }
                return CustomScrollView(
                  slivers: [
                    if (queue.active.isNotEmpty)
                      _section('正在下载', queue.active.toList()),
                    if (queue.waiting.isNotEmpty)
                      _section('等待中', queue.waiting.toList(), waiting: true),
                    if (queue.paused.isNotEmpty)
                      _section('已暂停', queue.paused.toList(), paused: true),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(
    String label,
    List<DownloadItem> items, {
    bool paused = false,
    bool waiting = false,
  }) => SliverList.builder(
    itemCount: items.length + 1,
    itemBuilder: (context, index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Text(
            '$label · ${items.length}',
            style: context.ui.caption.copyWith(fontWeight: FontWeight.w600),
          ),
        );
      }
      final item = items[index - 1];
      final file = item.file;
      final fraction = file.size > 0 ? item.received / file.size : 0.0;
      final color = paused || waiting ? context.ui.muted : context.highlight;
      return FileListRow(
        key: ObjectKey(item),
        name: file.name,
        preview: file.image || file.video
            ? _DownloadPreview(cache, item)
            : null,
        video: file.video,
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              item.conversation,
              style: context.ui.caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    waiting && item.received == 0
                        ? readableSize(file.size)
                        : '${readableSize(item.received)} / ${readableSize(file.size)}',
                    style: context.ui.caption.copyWith(color: color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!waiting)
                  Text(
                    '${(fraction * 100).floor()}%',
                    style: context.ui.caption.copyWith(color: color),
                  ),
              ],
            ),
            if (!waiting)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(
                  value: fraction,
                  color: color,
                  backgroundColor: context.ui.line,
                  minHeight: 3,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToolButton(
              paused ? LucideIcons.play : LucideIcons.pause,
              paused ? '继续下载' : '暂停下载',
              () => queue.manage(
                paused ? DownloadAction.resume : DownloadAction.pause,
                item,
              ),
              size: 17,
            ),
            ToolButton(
              LucideIcons.x,
              '取消下载',
              () => queue.manage(DownloadAction.cancel, item),
              size: 17,
            ),
          ],
        ),
      );
    },
  );
}

class _DownloadPreview extends StatefulWidget {
  const _DownloadPreview(this.cache, this.item);
  final AttachmentCache cache;
  final DownloadItem item;
  @override
  State<_DownloadPreview> createState() => _DownloadPreviewState();
}

class _DownloadPreviewState extends State<_DownloadPreview> {
  late final Future<File?> preview = widget.cache.downloadPreview(widget.item);

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      widget.item.file.video ? LucideIcons.fileVideo : LucideIcons.image,
      color: context.ui.muted,
    );
    return FutureBuilder<File?>(
      future: preview,
      builder: (_, snapshot) => snapshot.data == null
          ? fallback
          : Image.file(
              snapshot.data!,
              cacheWidth: 152,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}
