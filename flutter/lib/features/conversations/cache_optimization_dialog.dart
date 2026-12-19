import 'package:material_ui/material_ui.dart';

import '../../data/chat_api.dart';
import '../../data/chat_repository.dart';
import '../../domain/file_size.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';

Future<void> showCacheOptimization(
  BuildContext context,
  CacheOptimization task,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  animationStyle: context.dialogMotion,
  builder: (_) => _CacheOptimizationDialog(task),
);

class _CacheOptimizationDialog extends StatefulWidget {
  const _CacheOptimizationDialog(this.task);
  final CacheOptimization task;

  @override
  State<_CacheOptimizationDialog> createState() =>
      _CacheOptimizationDialogState();
}

class _CacheOptimizationDialogState extends State<_CacheOptimizationDialog> {
  CacheOptimization get task => widget.task;
  bool busy = false, done = false;
  String? error;
  String status = '正在准备';
  double? fraction;

  Future<void> _start() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task.run(
        progress: (label, value) {
          if (!mounted) return;
          setState(() {
            status = label;
            fraction = value;
          });
        },
      );
      done = true;
    } on ChatError catch (e) {
      error = e.message;
    } catch (_) {
      error = '优化中断，请检查网络和存储空间后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _skip() {
    try {
      task.finish();
      Navigator.of(context).pop();
    } on ChatError catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget _row(String name, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(child: Text(name)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && (done || error != null),
    child: AlertDialog(
      scrollable: true,
      title: Text(done ? '缓存优化完成' : '优化缓存', style: context.ui.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (done) ...[
              _row('已补全附件信息', '${task.updated} 条'),
              _row('已清理重复副本', '${task.copies} 份'),
              _row('已释放空间', readableSize(task.bytes)),
              if (task.missing > 0) ...[
                _row('服务端仍缺少哈希', '${task.missing} 条'),
                const Text('这些旧附件仍可按原文件 ID 读取。'),
              ],
              if (task.skipped > 0) _row('未能核对，已跳过', '${task.skipped} 项'),
            ] else if (busy) ...[
              Text(status),
              const SizedBox(height: 16),
              LinearProgressIndicator(value: fraction),
            ] else ...[
              if (task.started) const Text('已保留上次的优化进度，可以继续。'),
              const Text('更新本机旧附件的信息，让不同会话复用同一份缓存。核对内容一致后，会删除多余副本，保留一份供离线查看。'),
              const SizedBox(height: 10),
              const Text('不会重新下载附件或清空聊天记录。跳过后不再提醒。'),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        if (done)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          )
        else if (!busy) ...[
          TextButton(onPressed: _skip, child: const Text('跳过')),
          if (error != null)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后继续'),
            ),
          FilledButton(
            onPressed: _start,
            child: Text(task.started ? '继续优化' : '开始优化'),
          ),
        ],
      ],
    ),
  );
}
