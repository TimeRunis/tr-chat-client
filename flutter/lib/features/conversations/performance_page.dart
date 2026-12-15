import 'package:material_ui/material_ui.dart';

import '../../application/performance.dart';
import '../../ui/theme.dart';

class PerformancePage extends StatelessWidget {
  const PerformancePage(this.settings, {super.key});
  final PerformanceSettings settings;

  @override
  Widget build(BuildContext context) {
    Future<void> save({
      bool? autoplay,
      bool? glass,
      bool? animations,
      int? durationMs,
    }) async {
      try {
        await settings.save(
          autoplay: autoplay,
          glass: glass,
          animations: animations,
          durationMs: durationMs,
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('无法保存性能设置')));
        }
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text('性能设置', style: context.ui.title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListenableBuilder(
              listenable: settings,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                children: [
                  SwitchListTile.adaptive(
                    title: const Text('自动播放动图'),
                    subtitle: const Text('在聊天和群文件中播放不超过 5 MB 的动图。关闭后仍可点开原图播放。'),
                    value: settings.autoplay,
                    onChanged: (v) => save(autoplay: v),
                  ),
                  const Divider(height: 28),
                  SwitchListTile.adaptive(
                    title: const Text('界面动画'),
                    subtitle: const Text('控制会话、弹窗、导航和媒体预览的过渡动画。'),
                    value: settings.animations,
                    onChanged: (v) => save(animations: v),
                  ),
                  _DurationSlider(
                    milliseconds: settings.durationMs,
                    onApply: settings.animations
                        ? (v) => save(durationMs: v)
                        : null,
                  ),
                  const Divider(height: 28),
                  SwitchListTile.adaptive(
                    title: const Text('玻璃效果'),
                    subtitle: const Text('点按或拖动底部导航时显示液态玻璃动画。关闭后可减少图形处理开销。'),
                    value: settings.glass,
                    onChanged: (v) => save(glass: v),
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

class _DurationSlider extends StatefulWidget {
  const _DurationSlider({required this.milliseconds, this.onApply});
  final int milliseconds;
  final ValueChanged<int>? onApply;

  @override
  State<_DurationSlider> createState() => _DurationSliderState();
}

class _DurationSliderState extends State<_DurationSlider> {
  int? dragging;

  @override
  Widget build(BuildContext context) {
    final ms = dragging ?? widget.milliseconds;
    final enabled = widget.onApply != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: Text('动画时长')),
              Text(
                '$ms 毫秒',
                style: TextStyle(
                  color: enabled ? context.accent : context.ui.muted,
                ),
              ),
            ],
          ),
          Slider(
            value: ms.toDouble(),
            min: PerformanceSettings.minMs.toDouble(),
            max: PerformanceSettings.maxMs.toDouble(),
            divisions: 18,
            semanticFormatterCallback: (v) => '${v.round()} 毫秒',
            onChanged: enabled
                ? (v) => setState(() => dragging = v.round())
                : null,
            onChangeEnd: (v) {
              setState(() => dragging = null);
              widget.onApply?.call(v.round());
            },
          ),
          Row(
            children: [
              Text('快', style: context.ui.caption),
              const Spacer(),
              TextButton(
                onPressed: enabled && ms != PerformanceSettings.defaultMs
                    ? () => widget.onApply!(PerformanceSettings.defaultMs)
                    : null,
                child: const Text('恢复默认'),
              ),
              const Spacer(),
              Text('慢', style: context.ui.caption),
            ],
          ),
        ],
      ),
    );
  }
}
