import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

import '../../application/registration_controller.dart';
import '../../application/session_controller.dart';
import '../../data/saved_login.dart';
import '../../domain/registration.dart';
import '../../ui/controls.dart';
import '../conversations/about_page.dart';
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
  final accountMenu = MenuController();
  late final registration = RegistrationController(widget.session);
  String? warning;
  bool remember = false, forgetting = false;
  List<SavedLogin> logins = [];
  Map<String, SavedLoginAvatar> avatars = {};
  SavedLogin? selected;
  int selection = 0;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    password.addListener(() => revision++);
    registration.check(server);
    _restoreLogin();
  }

  Future<void> _restoreLogin() async {
    final request = ++revision;
    final endpoint = server;
    try {
      final entries = await widget.session.savedLogins();
      final savedAvatars = await widget.session.savedLoginAvatars();
      if (!mounted || endpoint != server) return;
      setState(() {
        logins = entries;
        avatars = savedAvatars;
        if (entries.isNotEmpty &&
            request == revision &&
            !registration.editing &&
            account.text.isEmpty &&
            password.text.isEmpty) {
          _fill(entries.first);
        }
      });
    } on Exception {
      if (mounted && request == revision) {
        setState(() => warning = '无法读取已保存的账号密码，请手动输入');
      }
    }
  }

  Widget _avatar(SavedLogin entry) {
    final bytes = avatars[accountKey(entry.account)]?.bytes;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        TrAvatar(
          entry.account,
          size: 32,
          image: bytes == null
              ? null
              : ResizeImage(
                  MemoryImage(bytes),
                  width: 64,
                  allowUpscaling: false,
                ),
        ),
        if (selected?.account == entry.account)
          Positioned(
            right: -3,
            bottom: -3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.accent,
                shape: BoxShape.circle,
                border: Border.all(color: context.ui.panel, width: 2),
              ),
              child: Icon(
                LucideIcons.check,
                size: 12,
                color: readableOn(context.accent),
              ),
            ),
          ),
      ],
    );
  }

  void _fill(SavedLogin? entry) {
    selection++;
    selected = entry;
    account.text = entry?.account ?? '';
    password.text = entry?.password ?? '';
    remember = entry?.password != null;
    warning = null;
  }

  Future<void> _remember(bool? value) async {
    if (value == null || forgetting || widget.session.busy) return;
    revision++;
    final current = selected;
    if (value || current == null || current.password == null) {
      setState(() => remember = value);
      return;
    }
    await _forget(current.account, removeAccount: false);
  }

  Future<void> _forget(String name, {required bool removeAccount}) async {
    if (forgetting || widget.session.busy) return;
    setState(() => forgetting = true);
    try {
      await widget.session.forgetLogin(name, removeAccount: removeAccount);
      if (!mounted) return;
      setState(() {
        if (removeAccount) {
          logins.removeWhere((entry) => entry.account == name);
          avatars.remove(accountKey(name));
          if (selected?.account == name) _fill(null);
        } else {
          selected = (account: name, password: null);
          logins[logins.indexWhere((entry) => entry.account == name)] =
              selected!;
          remember = false;
        }
        warning = null;
      });
    } on Exception {
      if (mounted) setState(() => warning = '删除保存的账号密码失败，请重试');
    } finally {
      if (mounted) setState(() => forgetting = false);
    }
  }

  Widget _accountOptions(BuildContext context, RawMenuOverlayInfo info) {
    final adaptive = context.trAdaptive;
    final field = info.anchorRect;
    final top = field.bottom + adaptive.space(4);
    final available =
        info.overlaySize.height -
        top -
        MediaQuery.viewPaddingOf(context).bottom -
        adaptive.space(8);
    return Positioned(
      left: field.left,
      top: top,
      width: field.width,
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: available.clamp(0.0, adaptive.componentSize(248)),
          ),
          child: TrCard(
            key: const ValueKey('login-account-menu'),
            padding: const EdgeInsets.all(4),
            child: ListView.builder(
              primary: false,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: logins.length,
              itemBuilder: (context, index) {
                final entry = logins[index];
                return TrMenuRow(
                  entry.account,
                  titleWidget: TrText(
                    entry.account,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    autoContrast: false,
                  ),
                  leading: _avatar(entry),
                  onTap: () {
                    accountMenu.close();
                    setState(() => _fill(entry));
                  },
                  trailing: TrToolButton(
                    LucideIcons.x,
                    '移除账号 ${entry.account}',
                    () {
                      accountMenu.close();
                      _forget(entry.account, removeAccount: true);
                    },
                    size: 16,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _accountField(bool enabled) => RawMenuAnchor(
    controller: accountMenu,
    overlayBuilder: _accountOptions,
    builder: (context, menu, _) => PopScope(
      canPop: !menu.isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && menu.isOpen) menu.close();
      },
      child: TextField(
        controller: account,
        onTap: menu.close,
        onChanged: (_) {
          menu.close();
          revision++;
          if (selected != null) {
            setState(() {
              selected = null;
              remember = false;
              password.clear();
            });
          }
        },
        enabled: enabled,
        autocorrect: false,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.username],
        decoration: InputDecoration(
          hintText: '账号',
          prefixIcon: const TrIcon(LucideIcons.userRound, size: 18),
          suffixIcon: logins.isEmpty
              ? null
              : TrToolButton(
                  menu.isOpen ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                  '选择登录账号',
                  !enabled
                      ? null
                      : () {
                          if (menu.isOpen) {
                            menu.close();
                          } else {
                            FocusScope.of(context).unfocus();
                            menu.open();
                          }
                        },
                ),
        ),
      ),
    ),
  );

  void _about() {
    FocusScope.of(context).unfocus();
    final session = widget.session;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            AboutPage(session.updates, proxy: session.network.proxy),
      ),
    );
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
      setState(() {
        logins = [];
        avatars = {};
        _fill(null);
      });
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
            TrToolButton(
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
                  if (selected != null) _fill(null);
                  remember = false;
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
        TrText('登录 TR Chat', style: ui.heading, textAlign: TextAlign.center),
        const SizedBox(height: 32),
        _accountField(!session.busy && !forgetting),
        const SizedBox(height: 12),
        TrPasswordField(
          key: ValueKey((server, selection)),
          controller: password,
          enabled: !session.busy,
          onSubmit: submit,
        ),
        CheckboxListTile(
          value: remember,
          onChanged: session.busy || forgetting ? null : _remember,
          title: const Text('记住密码', style: TextStyle(fontSize: 14)),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          dense: true,
          horizontalTitleGap: 6,
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: session.busy || forgetting ? null : submit,
          child: session.busy ? const TrBusy() : const Text('登录'),
        ),
        if (error != null)
          TrErrorLine(
            error,
            retry: session.canRestore ? session.restore : null,
          ),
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
                  TrToolButton(
                    LucideIcons.info,
                    '关于',
                    widget.session.busy || forgetting ? null : _about,
                    size: 21,
                  ),
                  TrToolButton(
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
