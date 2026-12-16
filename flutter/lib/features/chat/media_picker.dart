import 'dart:io';
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/chat_api.dart';
import '../../data/image_upload.dart';
import '../../data/local_files.dart';
import '../../data/media_library.dart';
import '../../domain/models.dart';
import '../../ui/avatar_crop_page.dart';
import '../../ui/controls.dart';
import '../../ui/fast_scroll_view.dart';
import '../../ui/media_tile.dart';
import '../../ui/theme.dart';

Future<Uint8List?> pickAvatar(
  BuildContext context, {
  bool group = false,
  List<String>? dropped,
}) async {
  final LocalMedia? media;
  if (dropped != null) {
    if (dropped.length != 1 || !LocalFiles.isImage(dropped.single)) {
      throw const ChatError('请拖入一张静态图片', 400);
    }
    media = LocalMedia.desktop(File(dropped.single));
  } else if (Theme.of(context).platform == TargetPlatform.windows) {
    final file = await LocalFiles.chooseAvatar();
    media = file == null ? null : LocalMedia.desktop(file);
  } else {
    media = await Navigator.push<LocalMedia>(
      context,
      MaterialPageRoute(builder: (_) => const MediaPicker.avatar()),
    );
  }
  if (media == null || !context.mounted) return null;
  final image = await decodeAvatar(await media.source());
  try {
    if (!context.mounted) return null;
    final route = MaterialPageRoute<Rect>(
      builder: (_) => AvatarCropPage(image, group: group),
    );
    final region = await Navigator.push(context, route);
    await route.completed;
    if (region == null || !context.mounted) return null;
    return await encodeAvatar(image, region);
  } finally {
    image.dispose();
  }
}

class MediaPicker extends StatefulWidget {
  const MediaPicker(
    this.destination, {
    super.key,
    this.library,
    this.autoplay = true,
  }) : avatar = false;
  const MediaPicker.avatar({super.key, this.library})
    : destination = '',
      autoplay = false,
      avatar = true;
  final bool avatar, autoplay;
  final String destination;
  final MediaLibrary? library;
  @override
  State<MediaPicker> createState() => _MediaPickerState();
}

class _MediaPickerState extends State<MediaPicker> with WidgetsBindingObserver {
  late final library =
      widget.library ?? MediaLibrary(imagesOnly: widget.avatar);
  List<MediaAlbum> albums = [];
  MediaAlbum? album;
  static const pageSize = 60;
  final pages = <int, Future<List<LocalMedia>>>{};
  int total = 0;
  final selected = <String, LocalMedia>{};
  bool loading = false, original = false, awaitingSettings = false;
  int preparing = 0;
  String? error;
  bool get sending => preparing > 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && awaitingSettings) {
      awaitingSettings = false;
      refresh();
    }
  }

  Future<void> refresh() async {
    if (loading || sending) return;
    setState(() {
      loading = true;
      error = null;
      selected.clear();
      pages.clear();
      total = 0;
      album = null;
      albums = [];
    });
    try {
      albums = await library.albums();
      if (mounted && albums.isNotEmpty) await change(albums.first);
    } catch (_) {
      error = '无法打开相册，请检查访问权限';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> change(MediaAlbum next) async {
    setState(() {
      album = next;
      pages.clear();
      total = 0;
      loading = true;
      error = null;
    });
    try {
      total = await next.count();
    } catch (_) {
      error = '无法读取相册，请重试';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget tile(BuildContext context, int index) {
    final page = index ~/ pageSize;
    final offset = index % pageSize;
    final future = pages.putIfAbsent(page, () => album!.load(page, pageSize));
    return FutureBuilder<List<LocalMedia>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError ||
            (snapshot.hasData && offset >= snapshot.data!.length)) {
          return IconButton(
            tooltip: '重新读取',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: () => change(album!),
          );
        }
        if (!snapshot.hasData) return ColoredBox(color: context.ui.soft);
        final item = snapshot.data![offset];
        if (widget.avatar && item.video) return const SizedBox.shrink();
        return MediaTile(
          key: ValueKey(item.id),
          preview: _Preview(item, autoplay: widget.autoplay),
          video: item.video,
          seconds: item.seconds,
          order: widget.avatar
              ? null
              : selected.keys.toList().indexOf(item.id) + 1,
          onTap: widget.avatar
              ? () => Navigator.pop(context, item)
              : () => setState(() {
                  if (selected.remove(item.id) == null) {
                    selected[item.id] = item;
                  }
                }),
        );
      },
    );
  }

  Future<void> settings() async {
    try {
      awaitingSettings = !library.limited;
      await library.settings();
      if (mounted && library.limited) await refresh();
    } catch (_) {
      if (mounted) setState(() => error = '请在系统设置中调整照片和视频权限');
    }
  }

  Future<void> send() async {
    if (selected.isEmpty || sending) return;
    final files = <PendingFile>[];
    try {
      for (final item in selected.values) {
        if (!mounted) return;
        setState(() => preparing = files.length + 1);
        files.add(await item.prepare(original));
      }
      if (!mounted) return;
      Navigator.pop(context, List<PendingFile>.of(files));
      files.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is ChatError ? e.message : '无法准备所选媒体，请检查权限和剩余空间'),
          ),
        );
      }
    } finally {
      for (final f in files) {
        await LocalFiles.release(f.path);
      }
      if (mounted) setState(() => preparing = 0);
    }
  }

  Widget grid() {
    if (library.denied) {
      return EmptyView(
        '需要相册访问权限',
        hint: widget.avatar ? '允许后即可选择头像' : '允许后即可选择图片和视频',
        icon: LucideIcons.images,
        action: TextButton(onPressed: settings, child: const Text('打开设置')),
      );
    }
    if (loading) return const Busy();
    if (total == 0 && error == null) {
      return EmptyView(
        widget.avatar ? '暂无图片' : '暂无图片或视频',
        icon: LucideIcons.images,
        action: TextButton(onPressed: refresh, child: const Text('刷新')),
      );
    }
    return FastScrollView(
      key: ObjectKey(album),
      slivers: [MediaGrid(count: total, builder: tile)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final count = selected.length;
    return PopScope(
      canPop: !sending,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: ui.canvas,
          titleSpacing: 0,
          leading: IconButton(
            icon: const Icon(LucideIcons.x),
            tooltip: '取消',
            onPressed: sending ? null : () => Navigator.pop(context),
          ),
          title: PopupMenuButton<MediaAlbum>(
            enabled: !sending && !loading && albums.length > 1,
            onSelected: change,
            itemBuilder: (_) => [
              for (final a in albums)
                PopupMenuItem(value: a, child: Text(a.name)),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    album?.name ?? (widget.avatar ? '选择头像' : '图片和视频'),
                    style: ui.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (albums.length > 1)
                  const Icon(LucideIcons.chevronDown, size: 18),
              ],
            ),
          ),
          actions: [
            if (library.limited)
              TextButton(
                onPressed: sending ? null : settings,
                child: const Text('管理访问范围'),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: Column(
                children: [
                  const Divider(),
                  if (error != null)
                    ErrorLine(
                      error!,
                      retry: album == null ? refresh : () => change(album!),
                    ),
                  Expanded(
                    child: AbsorbPointer(absorbing: sending, child: grid()),
                  ),
                  if (sending)
                    const LinearProgressIndicator()
                  else
                    const Divider(),
                  if (widget.avatar)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('选择一张图片作为头像', style: ui.caption),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: sending
                                  ? null
                                  : () => setState(() => original = !original),
                              child: Row(
                                children: [
                                  Checkbox(
                                    shape: const CircleBorder(),
                                    value: original,
                                    onChanged: sending
                                        ? null
                                        : (v) => setState(() => original = v!),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('原图上传'),
                                        Text(
                                          sending
                                              ? '正在准备 $preparing / $count'
                                              : '发送给 ${widget.destination}',
                                          style: ui.caption,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: sending || count == 0 ? null : send,
                            child: Text(count == 0 ? '发送' : '发送 ($count)'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview(this.item, {required this.autoplay});
  final LocalMedia item;
  final bool autoplay;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late final bytes = widget.item.thumbnail();
  late final animation = widget.item.animatedSource();
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final icon = Icon(
      item.video ? LucideIcons.video : LucideIcons.image,
      color: context.ui.muted,
    );
    final still = FutureBuilder(
      future: bytes,
      builder: (_, result) => result.data == null
          ? icon
          : Image.memory(
              result.data!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => icon,
            ),
    );
    if (item.video) return still;
    return FutureBuilder(
      future: animation,
      builder: (_, result) {
        final file = result.data;
        if (file == null) return still;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (widget.autoplay)
              Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: 360,
                frameBuilder: (_, child, frame, _) =>
                    frame == null ? still : child,
                errorBuilder: (_, _, _) => still,
              )
            else
              still,
            Positioned(
              left: 6,
              bottom: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  child: Text(
                    '动图',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
