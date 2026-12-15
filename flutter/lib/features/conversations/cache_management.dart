import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_cache.dart';
import '../../data/account_caches.dart';
import '../../ui/controls.dart';
import '../../ui/file_card.dart';
import '../../ui/theme.dart';

class CacheManagement extends StatefulWidget {
  const CacheManagement(this.cache, {super.key, this.accounts})
    : assert(cache != null || accounts != null);
  final AttachmentCache? cache;
  final AccountCaches? accounts;

  @override
  State<CacheManagement> createState() => _CacheManagementState();
}

class _CacheManagementState extends State<CacheManagement> {
  static const labels = {
    CacheKind.image: '图片',
    CacheKind.video: '视频',
    CacheKind.file: '其他文件',
    CacheKind.thumbnail: '缩略图',
    CacheKind.messages: '聊天记录',
  };
  static const colors = {
    CacheKind.image: Color(0xff6284be),
    CacheKind.video: Color(0xff8b78b7),
    CacheKind.file: Color(0xff509b89),
    CacheKind.thumbnail: Color(0xffc69154),
    CacheKind.messages: Color(0xff808994),
  };
  final selected = <CacheKind>{};
  late CachedAccount? scope =
      widget.accounts?.current ?? widget.accounts?.accounts.firstOrNull;
  String get scopeName {
    if (widget.accounts == null) return '当前账号';
    if (scope == null) return '本机全部账号';
    return '${scope!.label}${scope!.key == widget.accounts?.current?.key ? '（当前账号）' : ''}';
  }

  Map<CacheKind, int> usage = {};
  bool busy = false;
  String? error;
  int get total => usage.values.fold(0, (a, b) => a + b);
  int get amount => selected.fold(0, (a, b) => a + (usage[b] ?? 0));
  bool get all => usage.isNotEmpty && selected.containsAll(usage.keys);

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh({bool clear = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    if (clear) {
      try {
        await (widget.accounts?.clear(scope, selected) ??
            widget.cache!.clear(selected));
      } catch (_) {
        error = '部分缓存未能清理，请关闭正在使用的文件后重试';
      }
    }
    try {
      usage = await (widget.accounts?.usage(scope) ?? widget.cache!.usage());
      selected.retainAll(usage.keys);
      if (clear && error == null) selected.clear();
    } catch (_) {
      usage = {};
      selected.clear();
      error = '无法读取缓存占用，请重试';
    }
    if (mounted) {
      setState(() => busy = false);
      if (clear && error == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已清理所选缓存')));
      }
    }
  }

  Future<void> clean() async {
    final names = CacheKind.values
        .where(selected.contains)
        .map((k) => labels[k])
        .join('、');
    final ok = await confirm(
      context,
      '清理 ${readableSize(amount)} 缓存？',
      '将清理$scopeName的$names缓存。${scope == null ? '' : '\n${scope!.server}\n'}服务器上的记录会保留，离线时将无法再查看已清理的内容。',
      '确认清理',
    );
    if (ok && mounted) await refresh(clear: true);
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    return Scaffold(
      appBar: AppBar(
        title: Text('缓存管理', style: ui.title),
        actions: [
          ToolButton(LucideIcons.refreshCw, '刷新缓存占用', busy ? null : refresh),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: busy && usage.isEmpty
                ? const Busy()
                : ListView(
                    padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
                    children: [
                      if (widget.accounts case final accounts?)
                        PopupMenuButton<int>(
                          enabled: !busy && accounts.accounts.length > 1,
                          tooltip: '选择清理账号',
                          onSelected: (index) {
                            setState(() {
                              scope = index < 0
                                  ? null
                                  : accounts.accounts[index];
                              selected.clear();
                              usage = {};
                            });
                            refresh();
                          },
                          itemBuilder: (_) => [
                            for (final (index, account)
                                in accounts.accounts.indexed)
                              PopupMenuItem(
                                value: index,
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    '${account.label}${account == accounts.current ? '（当前账号）' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    account.server,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: scope?.key == account.key
                                      ? const Icon(LucideIcons.check, size: 17)
                                      : null,
                                ),
                              ),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                              value: -1,
                              child: Text('本机全部账号'),
                            ),
                          ],
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              scopeName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ui.title,
                            ),
                            subtitle: Text(
                              scope?.server ??
                                  '共 ${accounts.accounts.length} 个账号',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ui.caption,
                            ),
                            trailing: accounts.accounts.length > 1
                                ? const Icon(
                                    LucideIcons.chevronsUpDown,
                                    size: 18,
                                  )
                                : null,
                          ),
                        )
                      else
                        Text(
                          '当前账号的本机缓存',
                          style: ui.caption.copyWith(fontSize: 14),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        readableSize(total),
                        style: ui.heading.copyWith(fontSize: 34),
                      ),
                      const SizedBox(height: 18),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          height: 10,
                          child: total == 0
                              ? ColoredBox(color: ui.soft)
                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final kind in CacheKind.values)
                                      if (usage.containsKey(kind))
                                        Expanded(
                                          flex: usage[kind]!,
                                          child: ColoredBox(
                                            color: colors[kind]!,
                                          ),
                                        ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 26),
                      Row(
                        children: [
                          Expanded(child: Text('选择清理内容', style: ui.title)),
                          TextButton(
                            onPressed: busy || usage.isEmpty
                                ? null
                                : () => setState(() {
                                    if (all) {
                                      selected.clear();
                                    } else {
                                      selected.addAll(usage.keys);
                                    }
                                  }),
                            child: Text(all ? '取消全选' : '全选'),
                          ),
                        ],
                      ),
                      for (final kind in CacheKind.values)
                        CheckboxListTile(
                          value: selected.contains(kind),
                          checkboxShape: const CircleBorder(),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.only(left: 4),
                          secondary: Icon(
                            Icons.circle,
                            size: 11,
                            color: colors[kind],
                          ),
                          title: Row(
                            children: [
                              Expanded(child: Text(labels[kind]!)),
                              Text(
                                readableSize(usage[kind] ?? 0),
                                style: ui.caption.copyWith(fontSize: 14),
                              ),
                            ],
                          ),
                          onChanged: busy || !usage.containsKey(kind)
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    selected.add(kind);
                                  } else {
                                    selected.remove(kind);
                                  }
                                }),
                        ),
                      const Divider(),
                      const SizedBox(height: 16),
                      Text(
                        '仅清理所选账号的本机副本。服务器记录、待发消息、相册原件和另存的文件都会保留。',
                        style: ui.caption.copyWith(fontSize: 13, height: 1.6),
                      ),
                      if (error != null) ErrorLine(error!, retry: refresh),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: busy || amount == 0 ? null : clean,
                        child: busy
                            ? const Busy()
                            : Text(
                                amount == 0
                                    ? '清理缓存'
                                    : '清理 ${readableSize(amount)}',
                              ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
