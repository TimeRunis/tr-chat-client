import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/registration_controller.dart';
import '../../application/session_controller.dart';
import '../../domain/registration.dart';
import '../../ui/controls.dart';
import '../../ui/password_field.dart';
import '../../ui/theme.dart';
import 'registration_form.dart';
import 'server_settings_page.dart';
import '../conversations/cache_management.dart';

class LoginPage extends StatefulWidget {
  const LoginPage(this.session, {super.key});
  final SessionController session;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  String get server => widget.session.address;
  final account = TextEditingController(), password = TextEditingController();
  late final registration = RegistrationController(widget.session);
  String? warning;
  bool remember = false, forgetting = false;
  bool hasSavedLogin = false;
  bool filledPassword = false;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    registration.check(server);
    _restoreLogin();
  }

  Future<void> _restoreLogin() async {
    final request = ++revision;
    final endpoint = server;
    try {
      final saved = await widget.session.savedLogin();
      if (!mounted ||
          saved == null ||
          request != revision ||
          endpoint != server ||
          registration.editing ||
          account.text.isNotEmpty ||
          password.text.isNotEmpty) {
        return;
      }
      setState(() {
        account.text = saved.account;
        password.text = saved.password;
        hasSavedLogin = true;
        filledPassword = true;
        remember = true;
      });
    } on Exception {
      if (mounted && request == revision) {
        setState(() => warning = '无法读取已保存的账号密码，请手动输入');
      }
    }
  }

  Future<void> _remember(bool? value) async {
    if (value == null || forgetting || widget.session.busy) return;
    revision++;
    if (value || !hasSavedLogin) {
      setState(() => remember = value);
      return;
    }
    setState(() => forgetting = true);
    try {
      await widget.session.forgetLogin();
      if (!mounted) return;
      setState(() {
        remember = false;
        hasSavedLogin = false;
        warning = null;
      });
    } on Exception {
      if (mounted) setState(() => warning = '删除保存的账号密码失败，请重试');
    } finally {
      if (mounted) setState(() => forgetting = false);
    }
  }

  @override
  void dispose() {
    registration.dispose();
    account.dispose();
    password.dispose();
    super.dispose();
  }

  void submit() {
    if (widget.session.busy || registration.submitting || forgetting) return;
    revision++;
    setState(
      () => warning = account.text.trim().isEmpty || password.text.isEmpty
          ? '请填写账号和密码'
          : null,
    );
    if (warning == null) {
      widget.session.login(
        server,
        account.text,
        password.text,
        remember: remember,
      );
    }
  }

  Future<void> settings() async {
    FocusScope.of(context).unfocus();
    final previous = server;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ServerSettingsPage(widget.session)),
    );
    if (!mounted || saved != true) return;
    if (server != previous) {
      account.clear();
      password.clear();
      hasSavedLogin = false;
      filledPassword = false;
      remember = false;
      _restoreLogin();
    }
    warning = null;
    registration.check(server);
  }

  Widget _registrationAction() {
    final ui = context.ui;
    final r = registration;
    final closed = r.mode == RegistrationMode.closed;
    if (r.checking) return Center(child: Text('正在查询注册方式…', style: ui.caption));
    if (closed || r.checkError != null) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              closed ? '注册已关闭，请联系管理员' : r.checkError!,
              style: ui.caption,
            ),
          ),
          if (r.waitSeconds > 0)
            Text(' · ${r.waitSeconds} 秒后重试', style: ui.caption)
          else
            ToolButton(
              LucideIcons.refreshCw,
              '刷新注册方式',
              widget.session.busy ? null : () => r.check(server),
              size: 15,
            ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('还没有账号？', style: TextStyle(color: ui.muted, fontSize: 13)),
        TextButton(
          onPressed: widget.session.busy || forgetting
              ? null
              : () {
                  FocusScope.of(context).unfocus();
                  revision++;
                  if (filledPassword || hasSavedLogin) {
                    account.clear();
                    password.clear();
                    filledPassword = false;
                  }
                  warning = null;
                  r.check(server, openForm: true);
                },
          child: const Text('注册账号'),
        ),
      ],
    );
  }

  Widget _login() {
    final ui = context.ui;
    final session = widget.session;
    final error = warning ?? session.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('登录 TR Chat', style: ui.heading, textAlign: TextAlign.center),
        const SizedBox(height: 32),
        TextField(
          controller: account,
          onChanged: (_) {
            revision++;
            if (filledPassword) {
              filledPassword = false;
              password.clear();
            }
          },
          enabled: !session.busy,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(
            hintText: '账号',
            prefixIcon: Icon(LucideIcons.userRound, size: 18),
          ),
        ),
        const SizedBox(height: 12),
        PasswordField(
          key: ValueKey(server),
          controller: password,
          onChanged: (_) {
            revision++;
            filledPassword = false;
          },
          enabled: !session.busy,
          onSubmit: submit,
        ),
        if (!session.secondaryWindow)
          CheckboxListTile(
            value: remember,
            onChanged: session.busy || forgetting ? null : _remember,
            title: const Text('记住账号和密码', style: TextStyle(fontSize: 14)),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            horizontalTitleGap: 6,
          ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: session.busy || forgetting ? null : submit,
          child: session.busy ? const Busy() : const Text('登录'),
        ),
        if (error != null)
          ErrorLine(error, retry: session.canRestore ? session.restore : null),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: _registrationAction(),
        ),
        if (session.caches.accounts.isNotEmpty)
          TextButton.icon(
            onPressed: session.busy
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          CacheManagement(null, accounts: session.caches),
                    ),
                  ),
            icon: const Icon(LucideIcons.hardDrive, size: 16),
            label: const Text('缓存管理'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: registration,
    builder: (context, _) => PopScope(
      canPop: !registration.editing,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) registration.back();
      },
      child: Scaffold(
        appBar: registration.editing
            ? null
            : AppBar(
                automaticallyImplyLeading: false,
                backgroundColor: context.ui.canvas,
                actions: [
                  ToolButton(
                    LucideIcons.settings,
                    '服务器设置',
                    widget.session.busy || forgetting ? null : settings,
                    size: 21,
                  ),
                  const SizedBox(width: 12),
                ],
              ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: BrandMark(size: 56)),
                      const SizedBox(height: 20),
                      if (registration.editing)
                        RegistrationForm(
                          controller: registration,
                          server: server,
                          account: account,
                          password: password,
                        )
                      else
                        _login(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
