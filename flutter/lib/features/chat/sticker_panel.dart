import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/chat_api.dart';
import '../../domain/models.dart';
import '../../data/local_thumbnail.dart';
import '../../data/sticker_store.dart';
import '../../ui/controls.dart';
import '../../ui/emoji_tray.dart';
import '../../ui/media_tile.dart';
import '../../ui/theme.dart';

class StickerPanel extends StatefulWidget {
  const StickerPanel({
    super.key,
    required this.store,
    required this.autoplay,
    required this.insert,
    required this.backspace,
    required this.send,
    required this.inform,
  });

  final StickerStore store;
  final bool autoplay;
  final ValueChanged<String> insert, inform;
  final ValueChanged<Sticker> send;
  final VoidCallback backspace;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  List<Sticker> files = [];
  final selected = <Sticker>{};
  bool managing = false, loading = true, busy = false, failed = false;

  bool started = false;

  Future<void> _load() async {
    started = true;
    setState(() => loading = true);
    try {
      files = await widget.store.list();
      failed = false;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _toggle(Sticker file) {
    setState(() {
      managing = true;
      if (!selected.add(file)) selected.remove(file);
    });
  }

  Future<void> _remove() async {
    if (!await confirm(
          context,
          '删除选中的 ${selected.length} 个表情？',
          '将从当前账号的收藏中移除，已发送的消息会保留。',
          '删除',
        ) ||
        !mounted) {
      return;
    }
    await widget.store.remove(selected);
    if (!mounted) return;
    files = files.where((item) => !selected.contains(item)).toList();
    selected.clear();
    managing = false;
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) {
        widget.inform(e is ChatError ? e.message : '表情操作失败，请检查文件和存储权限');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = {
      for (final (index, sticker) in selected.indexed) sticker: index + 1,
    };
    return EmojiTray(
      insert: widget.insert,
      onFavorites: () {
        if (!started) _load();
      },
      backspace: widget.backspace,
      manage: busy
          ? const Busy()
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (managing)
                  IconButton(
                    tooltip: '删除所选表情',
                    onPressed: selected.isEmpty ? null : () => _run(_remove),
                    icon: Icon(
                      LucideIcons.trash2,
                      size: 19,
                      color: selected.isEmpty
                          ? context.ui.muted
                          : context.ui.danger,
                    ),
                  ),
                if (files.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() {
                      selected.clear();
                      managing = !managing;
                    }),
                    child: Text(managing ? '完成' : '管理'),
                  ),
              ],
            ),
      stickers: loading
          ? const Center(child: Busy())
          : failed
          ? Center(
              child: TextButton(
                onPressed: _load,
                child: const Text('无法读取收藏，点击重试'),
              ),
            )
          : files.isEmpty
          ? Center(child: Text('长按聊天图片，选择“添加到表情”', style: context.ui.caption))
          : AbsorbPointer(
              absorbing: busy,
              child: GridView.builder(
                primary: false,
                padding: const EdgeInsets.all(8),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 94,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                itemCount: files.length,
                itemBuilder: (context, index) {
                  final file = files[index];
                  return MediaTile(
                    key: ValueKey(file.id),
                    label: '收藏表情 ${index + 1}',
                    video: false,
                    order: managing ? orders[file] ?? 0 : null,
                    onLongPress: () => _toggle(file),
                    onTap: () => managing ? _toggle(file) : widget.send(file),
                    preview: _StickerImage(file, widget.store, widget.autoplay),
                  );
                },
              ),
            ),
    );
  }
}

class _StickerImage extends StatefulWidget {
  const _StickerImage(this.item, this.store, this.autoplay);
  final Sticker item;
  final StickerStore store;
  final bool autoplay;
  @override
  State<_StickerImage> createState() => _StickerImageState();
}

class _StickerImageState extends State<_StickerImage> {
  late final file = widget.store.content(widget.item);
  late final still = file.then((f) => localThumbnail(f, video: false));
  @override
  Widget build(BuildContext context) {
    const missing = Icon(LucideIcons.imageOff);
    if (widget.autoplay || !widget.item.animated) {
      return FutureBuilder(
        future: file,
        builder: (_, result) => result.hasError
            ? missing
            : result.data == null
            ? const Center(child: Busy())
            : Image.file(
                result.requireData,
                cacheWidth: 176,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => missing,
              ),
      );
    }
    return FutureBuilder(
      future: still,
      builder: (_, result) => result.hasError
          ? missing
          : result.data == null
          ? const Center(child: Busy())
          : Image.memory(result.data!, fit: BoxFit.cover),
    );
  }
}
