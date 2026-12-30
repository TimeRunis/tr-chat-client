import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../data/chat_api.dart';
import '../../data/document_folder.dart';
import '../../data/local_files.dart';
import '../../domain/models.dart';
import '../../ui/file_card.dart';

class DocumentPicker extends StatefulWidget {
  const DocumentPicker({super.key, this.choose = DocumentFolder.choose});
  final Future<DocumentFolder?> Function() choose;

  @override
  State<DocumentPicker> createState() => _DocumentPickerState();
}

class _DocumentPickerState extends State<DocumentPicker> {
  DocumentFolder? folder;
  bool busy = false;
  String? error;

  Future<void> run(Future<PendingFile?> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final file = await action();
      if (file == null) return;
      if (!mounted) {
        await LocalFiles.release(file.path);
        return;
      }
      Navigator.pop(context, file);
    } catch (e) {
      error = e is ChatError ? e.message : '无法读取，请重新选择或使用系统选择器';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void browse() => run(() async {
    folder = await widget.choose() ?? folder;
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final files = folder?.files;
    final rowGap = context.trAdaptive.space(12);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: TrText('选择文件', style: context.ui.title),
          actions: [
            TextButton(
              onPressed: busy ? null : () => run(LocalFiles.pick),
              child: const Text('系统选择器'),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TrColumn(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) TrErrorLine(error!),
                  if (files != null)
                    TrRow(
                      leading: const Icon(LucideIcons.folderOpen),
                      title: Text('当前文件夹 · ${files.length} 个文件'),
                      trailing: TextButton(
                        onPressed: busy ? null : browse,
                        child: const Text('切换文件夹'),
                      ),
                    ),
                  Expanded(
                    child: busy
                        ? const TrBusy()
                        : files == null
                        ? TrEmptyView(
                            '从文件夹选择',
                            hint: '打开文件夹后，可拖动右侧滑块快速定位文件。也可以用右上角的系统选择器直接选取单个文件。',
                            icon: LucideIcons.folderOpen,
                            action: FilledButton(
                              onPressed: browse,
                              child: const Text('打开文件夹'),
                            ),
                          )
                        : files.isEmpty
                        ? const TrEmptyView('当前目录没有文件', icon: LucideIcons.file)
                        : TrFastScrollView(
                            key: ObjectKey(folder),
                            slivers: [
                              SliverFixedExtentList.builder(
                                itemExtent:
                                    context.trAdaptive.componentSize(72) +
                                    rowGap,
                                itemCount: files.length,
                                itemBuilder: (context, index) {
                                  final doc = files[index];
                                  return Padding(
                                    padding: EdgeInsets.only(bottom: rowGap),
                                    child: TrRow(
                                      leading: const Icon(LucideIcons.file),
                                      title: Text(
                                        doc.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      subtitle: doc.size == null
                                          ? null
                                          : Text(
                                              readableSize(doc.size!),
                                              style: context.ui.caption,
                                            ),
                                      onTap: () => run(() => folder!.read(doc)),
                                    ),
                                  );
                                },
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
