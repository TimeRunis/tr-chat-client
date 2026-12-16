import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/session_controller.dart';
import '../../domain/network_settings.dart';
import '../../domain/registration.dart';
import '../../ui/controls.dart';
import '../../ui/theme.dart';

class ServerSettingsPage extends StatefulWidget {
  const ServerSettingsPage(this.session, {super.key});
  final SessionController session;

  @override
  State<ServerSettingsPage> createState() => _ServerSettingsPageState();
}

class _ServerSettingsPageState extends State<ServerSettingsPage> {
  late final address = TextEditingController(
    text: NetworkSettings.addressOf(widget.session.network.server),
  );
  late final port = TextEditingController(
    text: '${widget.session.network.server.port}',
  );
  late final proxyAddress = TextEditingController(
    text: widget.session.network.proxy?.host ?? '',
  );
  late final proxyPort = TextEditingController(
    text: widget.session.network.proxy?.port.toString() ?? '',
  );
  late bool https = widget.session.network.server.scheme == 'https';
  late bool useProxy = widget.session.network.proxy != null;
  late bool ignoreCertificate = widget.session.network.ignoreCertificate;
  bool certificateVisible = false;
  int httpsTaps = 0;
  Timer? tapWindow;
  bool testing = false, saving = false;
  String? message;
  bool? testSucceeded;

  @override
  void dispose() {
    tapWindow?.cancel();
    address.dispose();
    port.dispose();
    proxyAddress.dispose();
    proxyPort.dispose();
    super.dispose();
  }

  void _selectProtocol(Set<bool> selection) {
    // With emptySelectionAllowed a second tap on the selected segment
    // reports an empty set. Keep the protocol selected and count the tap.
    final next = selection.isEmpty ? https : selection.single;
    if (!next) {
      tapWindow?.cancel();
      httpsTaps = 0;
      setState(() {
        https = false;
        certificateVisible = false;
        ignoreCertificate = false;
        message = null;
      });
      return;
    }
    if (certificateVisible) return;
    if (httpsTaps == 0) {
      tapWindow = Timer(const Duration(seconds: 4), () => httpsTaps = 0);
    }
    httpsTaps++;
    if (!https || httpsTaps == 10) {
      setState(() {
        https = true;
        certificateVisible = httpsTaps == 10;
        message = null;
      });
    }
  }

  void _endpointChanged(String _) {
    if (ignoreCertificate || message != null) {
      setState(() {
        ignoreCertificate = false;
        message = null;
      });
    }
  }

  NetworkSettings _draft() => NetworkSettings.fromFields(
    address: address.text,
    port: port.text,
    https: https,
    proxyAddress: useProxy ? proxyAddress.text : null,
    proxyPort: useProxy ? proxyPort.text : null,
    ignoreCertificate: certificateVisible && ignoreCertificate,
  );

  Future<void> _test() async {
    FocusScope.of(context).unfocus();
    late NetworkSettings draft;
    try {
      draft = _draft();
    } on FormatException catch (e) {
      setState(() {
        message = e.message;
        testSucceeded = false;
      });
      return;
    }
    setState(() {
      testing = true;
      message = null;
      testSucceeded = null;
    });
    try {
      final mode = await widget.session.testConnection(draft);
      if (!mounted) return;
      final modeText = switch (mode) {
        RegistrationMode.open => '开放注册',
        RegistrationMode.invite => '邀请码注册',
        RegistrationMode.closed => '注册已关闭',
      };
      setState(() {
        message = '连接成功 · $modeText';
        testSucceeded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        message = e.toString();
        testSucceeded = false;
      });
    } finally {
      if (mounted) setState(() => testing = false);
    }
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    late NetworkSettings draft;
    try {
      draft = _draft();
    } on FormatException catch (e) {
      setState(() {
        message = e.message;
        testSucceeded = false;
      });
      return;
    }
    setState(() => saving = true);
    try {
      await widget.session.saveNetwork(draft);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          message = e.toString();
          testSucceeded = false;
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _section(String title, String subtitle, List<Widget> children) {
    final ui = context.ui;
    return Material(
      color: ui.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: ui.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: ui.title),
            const SizedBox(height: 4),
            Text(subtitle, style: ui.caption),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String hint, {
    TextInputType keyboard = TextInputType.text,
    String? label,
  }) => TextField(
    controller: controller,
    onChanged: controller == address || controller == port
        ? _endpointChanged
        : null,
    enabled: !testing && !saving,
    autocorrect: false,
    keyboardType: keyboard,
    textInputAction: TextInputAction.next,
    decoration: InputDecoration(hintText: hint, labelText: label),
  );

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final busy = testing || saving;
    return Scaffold(
      appBar: AppBar(
        title: const Text('服务器设置'),
        backgroundColor: ui.canvas,
        actions: [
          TextButton(onPressed: busy ? null : _save, child: const Text('保存')),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _section('服务地址', '填写域名或 IP，可在地址末尾保留反向代理路径。', [
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('HTTP')),
                        ButtonSegment(value: true, label: Text('HTTPS')),
                      ],
                      selected: {https},
                      emptySelectionAllowed: true,
                      onSelectionChanged: busy ? null : _selectProtocol,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _field(
                            address,
                            'chat.example.com 或 192.168.1.10/api',
                            label: '地址',
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 112,
                          child: _field(
                            port,
                            '8080',
                            label: '端口',
                            keyboard: TextInputType.number,
                          ),
                        ),
                      ],
                    ),
                  ]),
                  const SizedBox(height: 14),
                  _section('连接选项', '选项只作用于当前配置的服务器连接。', [
                    if (https && certificateVisible) ...[
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: ignoreCertificate,
                        onChanged: busy
                            ? null
                            : (value) => setState(() {
                                ignoreCertificate = value;
                                message = null;
                              }),
                        title: const Text('忽略 HTTPS 证书验证'),
                        subtitle: const Text('接受该服务器的无效证书，可能遭受中间人攻击'),
                      ),
                      const Divider(height: 22),
                    ],
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      value: useProxy,
                      onChanged: busy
                          ? null
                          : (value) => setState(() => useProxy = value),
                      title: const Text('使用 HTTP 代理'),
                    ),
                    if (useProxy) ...[
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _field(
                              proxyAddress,
                              '127.0.0.1',
                              label: '代理地址',
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 112,
                            child: _field(
                              proxyPort,
                              '7890',
                              label: '端口',
                              keyboard: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ]),
                  const SizedBox(height: 14),
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          Icon(
                            testSucceeded == true
                                ? LucideIcons.circleCheck
                                : LucideIcons.circleAlert,
                            size: 17,
                            color: testSucceeded == true
                                ? ui.success
                                : ui.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              message!,
                              style: TextStyle(
                                color: testSucceeded == true
                                    ? ui.success
                                    : ui.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : _test,
                    icon: testing
                        ? const Busy(size: 16)
                        : const Icon(LucideIcons.plugZap, size: 17),
                    label: Text(testing ? '正在测试连接' : '测试连接'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '更改连接设置后，登录页会重新检查注册方式。服务器设置会在退出登录后保留。',
                    textAlign: TextAlign.center,
                    style: ui.caption,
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
