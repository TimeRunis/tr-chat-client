import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/chat_controller.dart';
import '../../data/chat_api.dart';
import '../../domain/timeline.dart';
import '../../domain/x_post.dart';

import '../../ui/feedback.dart';

class XPostDialog extends StatefulWidget {
  const XPostDialog(this.chat, this.source, {super.key});
  final ChatController chat;
  final Timeline source;

  @override
  State<XPostDialog> createState() => _XPostDialogState();
}

class _XPostDialogState extends State<XPostDialog> {
  final link = TextEditingController();
  XPost? post;
  final selected = <int>{};
  bool resolving = false, submitting = false;
  String? error;

  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  Future<void> resolve() async {
    if (resolving || link.text.trim().isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      resolving = true;
      error = null;
      post = null;
      selected.clear();
    });
    try {
      final result = await widget.chat.resolveXPost(link.text.trim());
      if (!mounted) return;
      setState(() {
        post = result;
        selected.addAll([
          for (var index = 0; index < result.media.length; index++)
            if (result.media[index].url.isNotEmpty) index,
        ]);
      });
    } on ChatError catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '无法解析这条推文，请检查链接后重试');
    } finally {
      if (mounted) setState(() => resolving = false);
    }
  }

  Future<void> send() async {
    final value = post;
    if (value == null || selected.isEmpty || submitting) return;
    final target = widget.source;
    setState(() {
      submitting = true;
      error = null;
    });
    var submitted = 0;
    try {
      for (final index in selected.toList()..sort()) {
        if (!mounted || widget.chat.closed) return;
        final media = value.media[index];
        if (media.url.isEmpty) continue;
        await widget.chat.queueXMedia(
          target,
          media.url,
          name: 'x-post-${index + 1}.${media.filenameExtension}',
        );
        submitted++;
      }
      if (!mounted) return;
      if (submitted == 0) {
        setState(() => error = '所选媒体没有可下载地址');
        return;
      }
      showFeedback(
        context,
        '已将 $submitted 项推文媒体加入离线下载，并发送到${target.room.title}',
      );
      Navigator.pop(context);
    } on ChatError catch (e) {
      if (mounted) {
        setState(
          () => error = submitted == 0
              ? e.message
              : '已提交 $submitted 项，其余提交失败：${e.message}',
        );
      }
    } catch (_) {
      if (mounted) setState(() => error = '无法提交离线下载任务，请稍后重试');
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = post;
    return TrPanelDialog(
      'X 链接解析',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: link,
                  enabled: !resolving && !submitting,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => resolve(),
                  decoration: const InputDecoration(
                    hintText: '粘贴 X 推文链接',
                    prefixIcon: Icon(LucideIcons.link, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: resolving || submitting ? null : resolve,
                child: resolving ? const TrBusy() : const Text('解析'),
              ),
            ],
          ),
          if (value != null) ...[
            const SizedBox(height: 14),
            if (value.text.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 128),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.ui.soft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    value.text,
                    style: TextStyle(color: context.ui.ink, fontSize: 14),
                  ),
                ),
              ),
            if (value.text.isEmpty) Text('推文正文暂不可用', style: context.ui.caption),
            if (value.media.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text('这条推文没有可离线下载的媒体', style: context.ui.caption),
              )
            else ...[
              const SizedBox(height: 10),
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * .36).clamp(
                  148.0,
                  340.0,
                ),
                child: ListView.builder(
                  itemCount: value.media.length,
                  itemBuilder: (context, index) {
                    final media = value.media[index];
                    final isSelected = selected.contains(index);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: context.ui.panel,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: submitting
                              ? null
                              : () => setState(() {
                                  if (!selected.add(index)) {
                                    selected.remove(index);
                                  }
                                }),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 82,
                                  height: 64,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        _XPreviewImage(widget.chat, media),
                                        if (media.video)
                                          const ColoredBox(
                                            color: Colors.black26,
                                            child: Icon(
                                              LucideIcons.play,
                                              color: Colors.white,
                                              size: 24,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    media.url.isEmpty
                                        ? '${media.video ? '视频' : '图片'} ${index + 1} · 暂不可下载'
                                        : '${media.video ? '视频' : '图片'} ${index + 1}',
                                    style: TextStyle(
                                      color: context.ui.ink,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                Checkbox(
                                  value: isSelected,
                                  onChanged: submitting || media.url.isEmpty
                                      ? null
                                      : (checked) => setState(() {
                                          if (checked == true) {
                                            selected.add(index);
                                          } else {
                                            selected.remove(index);
                                          }
                                        }),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            if (value.media.isNotEmpty) const SizedBox(height: 8),
            if (value.media.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '将发送到「${widget.source.room.title}」',
                  style: context.ui.caption,
                ),
              ),
            if (value.media.isNotEmpty)
              FilledButton.icon(
                onPressed: selected.isEmpty || submitting ? null : send,
                icon: submitting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.download, size: 18),
                label: Text(
                  submitting ? '正在提交…' : '发送到当前会话（${selected.length}）',
                ),
              ),
          ],
          if (error != null) ...[
            const SizedBox(height: 10),
            TrErrorLine(error!),
          ],
        ],
      ),
    );
  }
}

class _XPreviewImage extends StatefulWidget {
  const _XPreviewImage(this.chat, this.media);
  final ChatController chat;
  final XPostMedia media;

  @override
  State<_XPreviewImage> createState() => _XPreviewImageState();
}

class _XPreviewImageState extends State<_XPreviewImage> {
  int attempt = 0;
  Timer? _fallback;
  bool _advancing = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _scheduleFallback();
  }

  @override
  void didUpdateWidget(_XPreviewImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media != widget.media) {
      attempt = 0;
      _advancing = false;
      _failed = false;
      _scheduleFallback();
    }
  }

  void _scheduleFallback() {
    _fallback?.cancel();
    _fallback = Timer(const Duration(seconds: 10), _advance);
  }

  void _advance() {
    if (!mounted) return;
    _advancing = false;
    final count = _urls.length;
    if (attempt + 1 >= count) {
      _fallback?.cancel();
      if (mounted && !_failed) setState(() => _failed = true);
      return;
    }
    _fallback?.cancel();
    setState(() {
      attempt++;
      _advancing = false;
      _scheduleFallback();
    });
  }

  List<String> get _urls => [
    widget.media.previewImageUrl,
    widget.media.previewProxyUrl,
    if (!widget.media.video) widget.media.url,
  ].where((url) => url.isNotEmpty).toSet().toList();

  @override
  void dispose() {
    _fallback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final urls = _urls;
    if (_failed || attempt >= urls.length) {
      return ColoredBox(
        color: context.ui.soft,
        child: Icon(LucideIcons.imageOff, color: context.ui.muted),
      );
    }
    final source = widget.chat.repo.api.xPreview(urls[attempt]);
    return Image.network(
      source.uri.toString(),
      key: ValueKey('${source.uri}#$attempt'),
      headers: source.headers,
      fit: BoxFit.cover,
      frameBuilder: (context, child, frame, synchronous) {
        if (frame != null) _fallback?.cancel();
        return child;
      },
      errorBuilder: (_, _, _) {
        if (!_advancing) {
          _advancing = true;
          _fallback?.cancel();
          WidgetsBinding.instance.addPostFrameCallback((_) => _advance());
        }
        return ColoredBox(
          color: context.ui.soft,
          child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
      },
    );
  }
}
