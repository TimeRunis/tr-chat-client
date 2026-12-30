import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/desktop_window.dart';
import '../../data/update_proxies.dart';
import '../../ui/window_frame.dart';
import '../../ui/feedback.dart';

class GeneralPage extends StatelessWidget {
  const GeneralPage(this.proxies, {super.key});
  final UpdateProxies proxies;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('通用设置', style: context.ui.title)),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            child: TrColumn(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (Theme.of(context).platform == TargetPlatform.windows) ...[
                  const _WindowSettings(),
                  const TrDivider(spacing: 0),
                ],
                _ProxySettings(proxies),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _WindowSettings extends StatefulWidget {
  const _WindowSettings();

  @override
  State<_WindowSettings> createState() => _WindowSettingsState();
}

class _WindowSettingsState extends State<_WindowSettings> {
  late Future<WindowPreferences> settings = WindowPreferences.read();
  bool visible = true;
  bool saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The close prompt can change this setting while the page is open.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !visible) settings = WindowPreferences.read();
    visible = current;
  }

  void reload() => setState(() {
    settings = WindowPreferences.read();
  });

  Future<void> save({WindowCloseAction? close, bool? minimize}) async {
    if (saving) return;
    saving = true;
    try {
      if (close != null) await WindowPreferences.setClose(close);
      if (minimize != null) await WindowPreferences.setMinimize(minimize);
      if (mounted) reload();
    } catch (_) {
      if (mounted) {
        showFeedback(context, '无法保存窗口设置，请重试');
      }
    } finally {
      saving = false;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: settings,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: reload,
            child: const Text('读取窗口设置失败，点击重试'),
          ),
        );
      }
      final value = snapshot.data;
      if (value == null) return const Center(child: TrBusy());
      return TrColumn(
        padding: EdgeInsets.zero,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('关闭窗口时', style: context.ui.title),
          TrTabs(
            const ['每次询问', '收起到托盘', '直接退出'],
            value.close.index,
            (index) => save(close: WindowCloseAction.values[index]),
          ),
          const TrDivider(spacing: 0),
          Text('最小化窗口时', style: context.ui.title),
          TrTabs(
            const ['最小化到任务栏', '收起到托盘'],
            value.minimizeToTray ? 1 : 0,
            (index) => save(minimize: index == 1),
          ),
          Text(
            '收起到托盘后，TR Chat 会继续运行。点击托盘图标可恢复窗口，右键可退出。',
            style: context.ui.caption,
          ),
        ],
      );
    },
  );
}

class _ProxySettings extends StatefulWidget {
  const _ProxySettings(this.proxies);
  final UpdateProxies proxies;

  @override
  State<_ProxySettings> createState() => _ProxySettingsState();
}

class _ProxySettingsState extends State<_ProxySettings> {
  late Future<UpdateProxyChoice> choice = widget.proxies.read();
  late Future<List<Uri>> sites = widget.proxies.sites();
  bool saving = false;

  Future<void> select(UpdateProxyChoice result) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.proxies.save(result);
      if (mounted) choice = Future.value(result);
    } catch (_) {
      if (mounted) showFeedback(context, '无法保存更新代理站设置');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: choice,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TrButton(
          '读取更新代理站失败，点击重试',
          style: TrButtonStyle.ghost,
          onPressed: () => setState(() => choice = widget.proxies.read()),
        );
      }
      final current = snapshot.data;
      if (current == null) return const Center(child: TrBusy());
      return FutureBuilder(
        future: sites,
        builder: (context, list) {
          final available = list.data ?? const <Uri>[];
          final loading = list.connectionState != ConnectionState.done;
          final options = <UpdateProxyChoice, String>{
            (mode: UpdateProxyMode.automatic, site: null): '自动',
            for (final site in available)
              (mode: UpdateProxyMode.manual, site: site): site.toString(),
            (mode: UpdateProxyMode.disabled, site: null): '关闭',
          };
          final detail = switch (current.mode) {
            UpdateProxyMode.disabled => '直接从 GitHub 下载更新包。',
            _ when loading => '正在获取代理站列表…',
            _ when list.hasError => '获取代理站失败，可刷新重试。暂时直连 GitHub。',
            _ when available.isEmpty => '服务器暂无代理站，直接从 GitHub 下载。',
            UpdateProxyMode.automatic => '按服务器提供的顺序逐个尝试，全部失败后直连 GitHub。',
            UpdateProxyMode.manual when !options.containsKey(current) =>
              '所选代理站已下线，请重新选择。当前直连 GitHub。',
            UpdateProxyMode.manual => '优先使用所选代理站，失败后直连 GitHub。',
          };
          return TrColumn(
            padding: EdgeInsets.zero,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: TrText('更新代理站', style: context.ui.title)),
                  TrToolButton(
                    LucideIcons.refreshCw,
                    '刷新代理站列表',
                    loading || saving
                        ? null
                        : () => setState(() => sites = widget.proxies.sites()),
                    size: 16,
                  ),
                ],
              ),
              TrSelect<UpdateProxyChoice>(
                options: options,
                value: current,
                hint: current.site?.toString() ?? '自动',
                onChanged: saving
                    ? null
                    : (value) {
                        if (value != current) select(value);
                      },
              ),
              TrText(detail, style: context.ui.caption),
            ],
          );
        },
      );
    },
  );
}
