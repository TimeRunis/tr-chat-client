import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../application/update_schedule.dart';
import '../data/app_update.dart';
import '../data/windows_update.dart';
import '../domain/file_size.dart';
import '../ui/file_card.dart';

class UpdateCheck extends StatefulWidget {
  const UpdateCheck({
    super.key,
    required this.child,
    required this.schedule,
    this.proxy,
    this.readVersion = readInstalledVersion,
  });
  final Widget child;
  final UpdateSchedule schedule;
  final Uri? proxy;
  final Future<String> Function() readVersion;
  @override
  State<UpdateCheck> createState() => _UpdateCheckState();
}

class _UpdateCheckState extends State<UpdateCheck> with WidgetsBindingObserver {
  Timer? timer;
  bool checking = false;
  bool foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.schedule.addListener(plan);
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.schedule.removeListener(plan);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (foreground) refresh();
  }

  Future<void> refresh() async {
    if (!mounted || !foreground || checking) return;
    try {
      await widget.schedule.load();
    } catch (_) {
      // Never assume automatic checks are enabled when preferences are unavailable.
    }
  }

  void plan() {
    timer?.cancel();
    if (!mounted || !foreground || checking) return;
    final delay = widget.schedule.remaining(DateTime.now());
    if (delay == null) return;
    if (delay == Duration.zero) {
      check();
    } else {
      timer = Timer(delay, refresh);
    }
  }

  Future<void> check() async {
    if (ModalRoute.isCurrentOf(context) != true) {
      timer = Timer(const Duration(minutes: 5), refresh);
      return;
    }
    checking = true;
    final client = UpdateService(widget.proxy, readVersion: widget.readVersion);
    try {
      final update = await client.check(proxies: widget.schedule.proxies);
      if (!mounted ||
          !foreground ||
          widget.schedule.remaining(DateTime.now()) != Duration.zero ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      if (update != null) {
        UpdateDialog.show(context, widget.proxy, release: update);
      }
      await widget.schedule.recordSuccess();
    } catch (_) {
      // A failed background check must not interrupt login or offline use.
    } finally {
      client.close();
      checking = false;
      if (mounted && foreground) {
        if (widget.schedule.remaining(DateTime.now()) == Duration.zero) {
          timer = Timer(const Duration(hours: 1), refresh);
        } else {
          plan();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog(
    this.proxy,
    this.release, {
    super.key,
    this.schedule,
    this.readVersion = readInstalledVersion,
    this.downloadTask,
  });
  final Uri? proxy;
  final AppUpdate? release;
  final UpdateSchedule? schedule;
  final Future<String> Function() readVersion;
  final UpdateDownloadTask? downloadTask;
  static Future<void> show(
    BuildContext context,
    Uri? proxy, {
    AppUpdate? release,
    UpdateSchedule? schedule,
    UpdateDownloadTask? downloadTask,
  }) => showDialog<void>(
    context: context,
    animationStyle: context.dialogMotion,
    builder: (_) => UpdateDialog(
      proxy,
      release,
      schedule: schedule,
      downloadTask: downloadTask,
    ),
  );
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late final service = UpdateService(
    widget.proxy,
    readVersion: widget.readVersion,
  );
  late AppUpdate? release = widget.release;
  File? file;
  bool get portable => release?.installer?.extension == 'zip';
  UpdateDownloadTask get task =>
      widget.downloadTask ?? UpdateDownloadTask.shared;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    task.addListener(changed);
    if (release == null) check();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  Future<void> check() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      release = await service.check(proxies: widget.schedule?.proxies);
      if (mounted) await widget.schedule?.recordSuccess();
    } on VersionUnavailable {
      error = '无法读取当前版本，暂时无法检查更新。';
    } catch (_) {
      error = '无法检查更新，请稍后重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> update() async {
    final asset = release?.installer;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (asset == null) {
        if (!await launchUrl(
          release?.page ?? Uri.parse(releases),
          mode: LaunchMode.externalApplication,
        )) {
          throw const FormatException();
        }
      } else {
        file =
            task.file ??
            await task.download(asset, (token, progress) async {
              final downloader = UpdateService(widget.proxy);
              try {
                return await downloader.download(
                  asset,
                  token,
                  progress,
                  mirrors: release!.mirrors,
                );
              } finally {
                downloader.close();
              }
            });
        if (!mounted) return;
        if (!await service.install(file!, asset, CancelToken())) {
          error = '请允许 TR Chat 安装应用，返回后点「继续安装」。';
          return;
        }
      }
      if (mounted) Navigator.pop(context);
    } on OtherWindowsOpen {
      error = '请先关闭此目录下的其他 TR Chat 窗口，再重试更新。';
    } on FileSystemException {
      error = portable
          ? '请检查磁盘空间及程序目录的写入权限，或从发布页下载 ZIP 并解压到可写目录。'
          : '更新未完成，请检查存储空间后重试。';
    } catch (_) {
      if (portable && file != null) {
        await WindowsUpdate.discardDownload(file!);
        await task.clearCompleted();
        file = null;
      }
      error =
          task.error is DioException &&
              (task.error! as DioException).type == DioExceptionType.cancel
          ? null
          : asset == null
          ? '无法打开发布页。'
          : '更新未完成，请重试或前往发布页下载。';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    task.removeListener(changed);
    service.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final latest = release;
    final current = latest?.current ?? service.current;
    final asset = latest?.installer;
    final downloading = task.downloading;
    return AlertDialog(
      scrollable: true,
      title: Text(
        latest == null ? '检查更新' : '发现新版本 ${latest.tag}',
        style: context.ui.title,
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (current != null) ...[
              Text('当前版本 $current', style: context.ui.caption),
              const SizedBox(height: 12),
            ],
            if (latest == null && !busy && error == null) const Text('暂未发现新版本'),
            if (latest != null && latest.notes.isNotEmpty)
              Text(latest.notes, maxLines: 10, overflow: TextOverflow.ellipsis),
            if (asset != null) ...[
              const SizedBox(height: 8),
              Text(
                '${portable ? "ZIP 压缩包" : "安装包"} ${readableSize(asset.size)} · 下载后校验 SHA-256',
                style: context.ui.caption,
              ),
              if (portable && !downloading) ...[
                const SizedBox(height: 8),
                Text(
                  busy && (file ?? task.file) != null
                      ? '正在校验并解压更新…'
                      : '解压完成后将自动重启 TR Chat。请先关闭其他窗口。',
                ),
              ],
            ],
            if (downloading) ...[
              const SizedBox(height: 10),
              Text(
                '${task.percent}% · ${task.bytesPerSecond == null ? "正在连接" : "${readableSize(task.bytesPerSecond!.round())}/s"}',
                style: context.ui.caption,
              ),
            ],
            if (busy || downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: downloading ? task.percent / 100 : null,
              ),
            ],
            if (error != null)
              Text(error!, style: TextStyle(color: context.ui.danger)),
          ],
        ),
      ),
      actions: [
        if (downloading)
          TextButton(onPressed: task.cancel, child: const Text('取消下载')),
        TextButton(
          onPressed: busy && !downloading ? null : () => Navigator.pop(context),
          child: Text(
            downloading
                ? '后台下载'
                : busy
                ? '处理中'
                : latest == null
                ? '关闭'
                : '稍后',
          ),
        ),
        if (!busy && !downloading && error != null && latest == null)
          TextButton(onPressed: check, child: const Text('重试')),
        if (!busy && !downloading && error != null && asset != null)
          TextButton(
            onPressed: () async {
              try {
                await launchUrl(
                  latest!.page,
                  mode: LaunchMode.externalApplication,
                );
              } catch (_) {
                if (mounted) setState(() => error = '无法打开发布页。');
              }
            },
            child: const Text('发布页'),
          ),
        if (!busy && !downloading && (latest != null || error != null))
          FilledButton(
            onPressed: update,
            child: Text(
              asset == null
                  ? '前往发布页'
                  : portable
                  ? (error == null ? '下载并解压' : '重试更新')
                  : file == null && task.file == null
                  ? '下载并安装'
                  : '继续安装',
            ),
          ),
      ],
    );
  }
}
