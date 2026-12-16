import 'package:material_ui/material_ui.dart';

import '../../application/desktop_window.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';
import '../../ui/window_frame.dart';

class GeneralPage extends StatefulWidget {
  const GeneralPage({super.key});

  @override
  State<GeneralPage> createState() => _GeneralPageState();
}

class _GeneralPageState extends State<GeneralPage> {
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
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法保存窗口设置，请重试')));
      }
    } finally {
      saving = false;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('通用设置', style: context.ui.title)),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: FutureBuilder(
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
              if (value == null) return const Center(child: Busy());
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text('关闭窗口时', style: context.ui.title),
                  const SizedBox(height: 10),
                  Tabs(
                    const ['每次询问', '收起到托盘', '直接退出'],
                    value.close.index,
                    (index) => save(close: WindowCloseAction.values[index]),
                  ),
                  const Divider(height: 40),
                  Text('最小化窗口时', style: context.ui.title),
                  const SizedBox(height: 10),
                  Tabs(
                    const ['最小化到任务栏', '收起到托盘'],
                    value.minimizeToTray ? 1 : 0,
                    (index) => save(minimize: index == 1),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '收起到托盘后，TR Chat 会继续运行。点击托盘图标可恢复窗口，右键可退出。',
                    style: context.ui.caption,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
