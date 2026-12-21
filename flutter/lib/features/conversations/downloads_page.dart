import 'dart:async';
import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../application/offline_downloads.dart';
import '../../data/attachment_cache.dart';
import '../../data/chat_api.dart';
import '../../domain/downloads.dart';
import '../../domain/file_size.dart';
import '../../domain/models.dart';
import '../../domain/offline_download.dart';
import '../../ui/controls.dart';
import '../../ui/conversation_transition.dart';
import '../../ui/file_list_row.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';
import '../chat/attachment_view.dart';

Future<void> showDownloads(
  BuildContext context,
  AttachmentCache cache,
  ChatController chat,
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
    pageBuilder: (_, _, _) => DownloadsPage(cache, chat),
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
  const DownloadShortcut(this.queue, this.offline, this.onOpen, {super.key});
  final Downloads queue;
  final OfflineDownloads offline;
  final ValueChanged<BuildContext> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([queue, offline]),
    builder: (context, _) {
      if (queue.isEmpty) {
        final activeOffline = offline.active.isNotEmpty;
        return PanelAnchor(
          builder: (source) => IconButton(
            tooltip: '查看下载任务',
            onPressed: () => onOpen(source),
            icon: Badge(
              isLabelVisible: activeOffline,
              smallSize: 7,
              backgroundColor: context.highlight,
              child: Icon(
                LucideIcons.download,
                size: 18,
                color: activeOffline ? context.highlight : context.ui.muted,
              ),
            ),
          ),
        );
      }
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
                    value: summary.total == 0 ? null : summary.fraction,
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

class DownloadsPage extends StatefulWidget {
  const DownloadsPage(this.cache, this.chat, {super.key});
  final AttachmentCache cache;
  final ChatController chat;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  int tab = 0;
  Timer? poll;
  final offlineScroll = ScrollController();
  AttachmentCache get cache => widget.cache;
  ChatController get chat => widget.chat;
  Downloads get queue => cache.downloads;

  @override
  void initState() {
    super.initState();
    unawaited(chat.offlineDownloads.refresh());
    poll = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(chat.offlineDownloads.refresh(quiet: true)),
    );
  }

  @override
  void dispose() {
    poll?.cancel();
    offlineScroll.dispose();
    super.dispose();
  }

  List<DownloadItem> get mediaQueue => [
    ...queue.active.where((item) => item.file.image),
    ...queue.waiting.where((item) => item.file.image),
    ...queue.paused.where((item) => item.file.image),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.ui.canvas,
        title: Text('下载', style: context.ui.title),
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
              listenable: Listenable.merge([queue, chat.offlineDownloads]),
              builder: (context, _) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: Tabs(
                      const ['消息下载', '文件下载', '离线下载'],
                      tab,
                      (value) => setState(() => tab = value),
                    ),
                  ),
                  Expanded(
                    child: switch (tab) {
                      0 => _mediaList(),
                      1 => _filesList(),
                      _ => _offlineList(),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mediaList() => mediaQueue.isEmpty
      ? const EmptyView('没有正在下载的图片', icon: LucideIcons.image)
      : CustomScrollView(
          slivers: [
            _section('图片与视频缩略图、图片原图', mediaQueue),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );

  Widget _filesList() {
    final history = cache.downloadedFiles;
    if (!queue.active.any((item) => !item.file.image) &&
        !queue.waiting.any((item) => !item.file.image) &&
        !queue.paused.any((item) => !item.file.image) &&
        history.isEmpty) {
      return const EmptyView('没有下载文件', icon: LucideIcons.fileDown);
    }
    return CustomScrollView(
      slivers: [
        if (queue.active.any((item) => !item.file.image))
          _section(
            '正在下载',
            queue.active.where((item) => !item.file.image).toList(),
          ),
        if (queue.waiting.any((item) => !item.file.image))
          _section(
            '等待中',
            queue.waiting.where((item) => !item.file.image).toList(),
            waiting: true,
          ),
        if (queue.paused.any((item) => !item.file.image))
          _section(
            '已暂停',
            queue.paused.where((item) => !item.file.image).toList(),
            paused: true,
          ),
        if (history.isNotEmpty) _historySection(history),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _historySection(List<Json> rows) => SliverList.builder(
    itemCount: rows.length + 1,
    itemBuilder: (context, index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Text(
            '已下载 · ${rows.length}',
            style: context.ui.caption.copyWith(fontWeight: FontWeight.w600),
          ),
        );
      }
      final row = rows[index - 1];
      final file = Attachment.fromJson(row['file'] as Json);
      final room = Conversation.fromJson(row['header'] as Json);
      final completed = DateTime.fromMillisecondsSinceEpoch(
        row['completedAt'] as int,
      ).toLocal();
      return FileListRow(
        name: file.name,
        video: file.video,
        subtitle: Text(
          '${room.title} · ${readableSize(file.size)} · ${completed.month}/${completed.day}',
          style: context.ui.caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => openRecord(row),
        trailing: ToolButton(
          LucideIcons.trash2,
          '删除记录',
          () => removeRecord(row),
          size: 17,
        ),
      );
    },
  );

  Future<void> openRecord(Json row) async {
    try {
      final room = Conversation.fromJson(row['header'] as Json);
      final file = Attachment.fromJson(row['file'] as Json);
      final timeline = chat.repo.rooms[room.id];
      if (timeline == null || timeline.room.membership != room.membership) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('对应会话记录不可用')));
        return;
      }
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              AttachmentView(chat, timeline, file, downloadOnly: true),
        ),
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开已下载文件')));
      }
    }
  }

  void removeRecord(Json row) {
    cache.removeDownloadedFile(row['id'] as String);
    setState(() {});
  }

  Widget _offlineList() => ListenableBuilder(
    listenable: chat.offlineDownloads,
    builder: (context, _) {
      final tasks = chat.offlineDownloads.items;
      if (tasks.isEmpty) {
        if (chat.offlineDownloads.loading) return const Busy();
        return EmptyView(
          chat.offlineDownloads.error ?? '暂无离线下载任务',
          icon: LucideIcons.cloudDownload,
          action: chat.offlineDownloads.error == null
              ? null
              : TextButton(
                  onPressed: () => chat.offlineDownloads.refresh(),
                  child: const Text('重试'),
                ),
        );
      }
      return RefreshIndicator(
        onRefresh: () => chat.offlineDownloads.refresh(),
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.extentAfter < 240 &&
                chat.offlineDownloads.hasMore) {
              unawaited(chat.offlineDownloads.loadMore());
            }
            return false;
          },
          child: ListView.builder(
            controller: offlineScroll,
            itemCount:
                tasks.length +
                (chat.offlineDownloads.hasMore ||
                        chat.offlineDownloads.loadingMore ||
                        chat.offlineDownloads.error != null
                    ? 1
                    : 0),
            itemBuilder: (context, index) {
              if (index == tasks.length) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: chat.offlineDownloads.loadingMore
                      ? const Busy()
                      : chat.offlineDownloads.error != null
                      ? TextButton(
                          onPressed: chat.offlineDownloads.loadMore,
                          child: Text(
                            '加载失败，点击重试：${chat.offlineDownloads.error}',
                          ),
                        )
                      : const Busy(),
                );
              }
              return _offlineRow(tasks[index]);
            },
          ),
        ),
      );
    },
  );

  Widget _offlineRow(OfflineDownload task) {
    final room = chat.repo.rooms[task.conversationId]?.room;
    final uploading = task.state == 'uploading' || task.state == 'sending';
    final progress = uploading ? task.uploaded : task.downloaded;
    final total = task.total;
    final color = task.state == 'failed'
        ? context.ui.danger
        : task.state == 'cancelled'
        ? context.ui.muted
        : context.highlight;
    return ListTile(
      leading: Icon(
        task.mediaType.startsWith('video/')
            ? LucideIcons.fileVideo
            : task.mediaType.startsWith('image/')
            ? LucideIcons.image
            : LucideIcons.fileDown,
        color: color,
      ),
      title: Text(
        task.name.isEmpty ? '推文媒体 · ${task.sourceHost}' : task.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${room?.title ?? '会话 ${task.conversationId}'} · ${task.label}${task.error.isEmpty ? '' : ' · ${task.error}'}',
            style: context.ui.caption.copyWith(
              color: task.state == 'failed' ? context.ui.danger : null,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (task.active)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: LinearProgressIndicator(
                value: total > 0 ? (progress / total).clamp(0, 1) : null,
                minHeight: 3,
                color: color,
                backgroundColor: context.ui.line,
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (task.active)
            Text(
              total > 0 ? '${(task.fraction * 100).floor()}%' : '处理中',
              style: context.ui.caption.copyWith(color: color),
            )
          else
            Icon(
              task.state == 'completed'
                  ? LucideIcons.check
                  : task.state == 'cancelled'
                  ? LucideIcons.circleSlash
                  : LucideIcons.x,
              size: 18,
              color: color,
            ),
          if (task.cancellable)
            ToolButton(
              chat.offlineDownloads.cancelling(task.id)
                  ? LucideIcons.loaderCircle
                  : LucideIcons.x,
              chat.offlineDownloads.cancelling(task.id) ? '正在取消' : '取消离线下载',
              chat.offlineDownloads.cancelling(task.id)
                  ? null
                  : () => cancelOfflineTask(task),
              size: 17,
            ),
        ],
      ),
    );
  }

  Future<void> cancelOfflineTask(OfflineDownload task) async {
    if (!await confirm(
      context,
      '取消离线下载？',
      '将停止“${task.name.isEmpty ? task.sourceHost : task.name}”的下载。进入上传阶段后无法取消。',
      '取消任务',
    )) {
      return;
    }
    try {
      await chat.offlineDownloads.cancel(task.id);
    } on ChatError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      unawaited(chat.offlineDownloads.refresh(quiet: true));
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('取消失败，请刷新任务状态后重试')));
      }
    }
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
        name: item.thumbnail ? '${file.name} · 缩略图' : file.name,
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
                    item.thumbnail
                        ? '图片缩略图'
                        : waiting && item.received == 0
                        ? readableSize(file.size)
                        : '${readableSize(item.received)} / ${readableSize(file.size)}',
                    style: context.ui.caption.copyWith(color: color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!waiting && !item.thumbnail)
                  Text(
                    '${(fraction * 100).floor()}%',
                    style: context.ui.caption.copyWith(color: color),
                  ),
              ],
            ),
            if (!waiting && !item.thumbnail)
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
            if (!item.thumbnail) ...[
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
