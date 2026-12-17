import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../domain/timeline.dart';
import '../../ui/controls.dart';
import '../../ui/file_card.dart';
import '../../ui/fast_scroll_view.dart';
import '../../ui/media_tile.dart';
import '../../ui/theme.dart';
import '../chat/forward_message.dart';
import '../chat/image_gallery.dart';
import '../chat/thumbnail.dart';
import '../conversations/time_label.dart';

class GroupFiles extends StatefulWidget {
  const GroupFiles(
    this.chat,
    this.timeline, {
    super.key,
    this.initialCategory = FileCategory.all,
  });
  final FileCategory initialCategory;
  final ChatController chat;
  final Timeline timeline;
  @override
  State<GroupFiles> createState() => _GroupFilesState();
}

class _FileList {
  final items = <GroupFile>[];
  final seen = <String>{};
  String? cursor, error;
  bool loaded = false;
  Future<void>? pending;
  bool get busy => pending != null;
  bool grid = true;
}

class _GroupFilesState extends State<GroupFiles> {
  final lists = <FileCategory, _FileList>{};
  late FileCategory category = widget.initialCategory;
  ChatController get chat => widget.chat;
  bool get local => chat.localOnly || !timeline.room.group;
  late bool lastLocal = local;
  late int fileRevision;
  Timeline get timeline => widget.timeline;
  _FileList get current => lists.putIfAbsent(category, _FileList.new);
  bool get media =>
      category == FileCategory.image || category == FileCategory.video;

  @override
  void initState() {
    super.initState();
    lastLocal = local;
    fileRevision = timeline.fileRevision;
    chat.addListener(check);
    load();
  }

  @override
  void dispose() {
    chat.removeListener(check);
    super.dispose();
  }

  void check() {
    if (!chat.repo.owns(timeline)) {
      if (lists.isNotEmpty) setState(lists.clear);
    } else if (lastLocal != local) {
      lastLocal = local;
      lists.clear();
      load();
    } else if (fileRevision != timeline.fileRevision) {
      fileRevision = timeline.fileRevision;
      setState(() {
        for (final list in lists.values) {
          list.items.removeWhere((item) => timeline.isRecalled(item.messageId));
          for (var i = 0; i < list.items.length; i++) {
            list.items[i] = timeline.latestFile(list.items[i]);
          }
        }
      });
      if (current.items.isEmpty && current.cursor != null) load();
    }
  }

  Future<void> load({bool refresh = false}) {
    final list = current;
    if (!chat.repo.owns(timeline)) return Future.value();
    return list.pending ??= _fetch(list, refresh);
  }

  Future<void> _fetch(_FileList list, bool refresh) async {
    setState(() => list.error = null);
    try {
      final page = await chat.groupFiles(
        timeline,
        category,
        refresh ? null : list.cursor,
      );
      if (!mounted || !chat.repo.owns(timeline)) return;
      if (refresh) {
        list.items.clear();
        list.seen.clear();
      }
      final ids = list.items.map((item) => item.messageId).toSet();
      list.items.addAll(
        page.items.where(
          (item) =>
              !timeline.isRecalled(item.messageId) && ids.add(item.messageId),
        ),
      );
      final next = page.next;
      list.cursor = next != null && next.isNotEmpty && list.seen.add(next)
          ? next
          : null;
      list.loaded = true;
    } on ChatError catch (e) {
      list.error = e.message;
    } finally {
      if (mounted) setState(() => list.pending = null);
    }
  }

  // The footer enters the viewport cache just before the last row becomes
  // visible. Short pages trigger it too, even before the first scroll gesture.
  Widget _moreFiles(_FileList list) {
    final cursor = list.cursor;
    return SliverLayoutBuilder(
      builder: (_, bounds) {
        if (bounds.remainingCacheExtent > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                current == list &&
                list.cursor == cursor &&
                list.error == null &&
                !list.busy) {
              load();
            }
          });
        }
        return const SliverToBoxAdapter(child: SizedBox(height: 1));
      },
    );
  }

  void select(int index) {
    setState(() => category = FileCategory.values[index]);
    if (!current.loaded) load();
  }

  void open(GroupFile item) {
    // Share the same in-flight request and cursor as the grid. A page in
    // "All" may contain no photos, so an empty page is not the end.
    final list = current;
    var offset = list.items.length;
    Future<List<GroupFile>?> nextFiles() async {
      if (!mounted || current != list) return null;
      if (offset >= list.items.length) {
        if (!list.busy && list.cursor == null) return null;
        await load();
      }
      if (!mounted || list != current || list.error != null) return null;
      final page = list.items.skip(offset).toList();
      offset = list.items.length;
      return page;
    }

    openAttachment(
      context,
      chat,
      timeline,
      item.messageId,
      item.file,
      files: list.items,
      nextFiles: nextFiles,
      showGrid: (gallery) {
        if (!mounted) return;
        select(FileCategory.image.index);
        setState(() => current.grid = true);
        Navigator.pop(gallery);
      },
    );
  }

  Widget forwardable(GroupFile item, Widget child) {
    void forward() => showForwardMessage(context, chat, timeline, item);
    return GestureDetector(
      key: ValueKey(item.messageId),
      onLongPress: forward,
      onSecondaryTap: forward,
      child: child,
    );
  }

  Widget row(GroupFile item) {
    final file = item.file;
    return ListTile(
      onTap: () => open(item),
      leading: Container(
        width: 52,
        height: 52,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: context.ui.soft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: file.image || file.video
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Thumbnail(
                    chat,
                    timeline,
                    file,
                    compact: true,
                    messageId: item.messageId,
                  ),
                  if (file.video)
                    const ColoredBox(
                      color: Colors.black38,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                      ),
                    ),
                ],
              )
            : const Icon(LucideIcons.file),
      ),
      title: Text(
        file.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        [
          if (file.isInvalid) '附件已失效',
          item.senderName,
          readableSize(file.size),
        ].join(' · '),
        style: context.ui.caption,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(listLabel(item.sent), style: context.ui.caption),
    );
  }

  Widget content() {
    if (!chat.repo.owns(timeline)) return const EmptyView('群聊已失效');
    final list = current;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Tabs(const ['全部', '图片', '视频', '文件'], category.index, select),
        ),
        const Divider(),
        if (list.error != null)
          ErrorLine(
            list.error!,
            retry: () => load(refresh: list.cursor == null),
          ),
        Expanded(
          child:
              list.items.isEmpty &&
                  list.loaded &&
                  list.cursor == null &&
                  !list.busy
              ? EmptyView(
                  local ? '本机暂无已缓存附件' : '暂无附件',
                  icon: LucideIcons.folderOpen,
                )
              : FastScrollView(
                  key: PageStorageKey((category, list.grid)),
                  slivers: [
                    if (media && list.grid)
                      MediaGrid(
                        count: list.items.length,
                        builder: (_, i) {
                          final item = list.items[i];
                          final file = item.file;
                          return forwardable(
                            item,
                            MediaTile(
                              preview: Thumbnail(
                                chat,
                                timeline,
                                file,
                                compact: true,
                                messageId: item.messageId,
                              ),
                              label: file.name,
                              video: file.video,
                              onTap: () => open(item),
                            ),
                          );
                        },
                      )
                    else
                      SliverList.builder(
                        itemCount: list.items.length,
                        itemBuilder: (_, i) =>
                            forwardable(list.items[i], row(list.items[i])),
                      ),
                    if (list.busy)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Busy(),
                        ),
                      )
                    else if (list.cursor != null && list.error == null)
                      _moreFiles(list),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(local ? '已缓存文件' : '群文件', style: context.ui.title),
      backgroundColor: context.ui.canvas,
      actions: [
        if (chat.repo.owns(timeline) && media)
          ToolButton(
            current.grid ? LucideIcons.list : LucideIcons.layoutGrid,
            current.grid ? '切换为列表' : '切换为网格',
            () => setState(() => current.grid = !current.grid),
          ),
        if (chat.repo.owns(timeline))
          ToolButton(
            LucideIcons.refreshCw,
            '刷新群文件',
            current.busy ? null : () => load(refresh: true),
          ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: content(),
        ),
      ),
    ),
  );
}
