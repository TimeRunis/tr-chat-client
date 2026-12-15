import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../application/registration_controller.dart';
import '../../domain/registration.dart';
import '../../ui/controls.dart';
import '../../ui/password_field.dart';
import '../../ui/theme.dart';

class RegistrationForm extends StatefulWidget {
  const RegistrationForm({
    super.key,
    required this.controller,
    required this.server,
    required this.account,
    required this.password,
  });
  final RegistrationController controller;
  final String server;
  final TextEditingController account, password;

  @override
  State<RegistrationForm> createState() => _RegistrationFormState();
}

class _RegistrationFormState extends State<RegistrationForm> {
  final name = TextEditingController(), invite = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    invite.dispose();
    super.dispose();
  }

  void submit() {
    widget.controller.submit(
      Registration(
        account: widget.account.text,
        password: widget.password.text,
        displayName: name.text,
        inviteCode: invite.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final controller = widget.controller;
    final needCode = controller.mode == RegistrationMode.invite;
    final enabled = !controller.submitting;
    final wait = controller.waitSeconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('创建账号', style: ui.heading, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(widget.server, style: ui.caption, textAlign: TextAlign.center),
        const SizedBox(height: 24),
        TextField(
          controller: widget.account,
          enabled: enabled,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.newUsername],
          decoration: const InputDecoration(
            hintText: '账号',
            prefixIcon: Icon(LucideIcons.userRound, size: 18),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          enabled: enabled,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.nickname],
          decoration: const InputDecoration(
            hintText: '显示名称（选填）',
            prefixIcon: Icon(LucideIcons.contact, size: 18),
          ),
        ),
        const SizedBox(height: 12),
        PasswordField(
          controller: widget.password,
          enabled: enabled,
          onSubmit: submit,
          newPassword: true,
          next: needCode,
        ),
        if (needCode) ...[
          const SizedBox(height: 12),
          TextField(
            controller: invite,
            enabled: enabled,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => submit(),
            decoration: const InputDecoration(
              hintText: '邀请码',
              prefixIcon: Icon(LucideIcons.ticket, size: 18),
            ),
          ),
        ],
        if (controller.error != null) ErrorLine(controller.error!),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: enabled && wait == 0 ? submit : null,
          child: !enabled
              ? const Busy()
              : Text(wait > 0 ? '$wait 秒后重试' : '注册并登录'),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: enabled ? controller.back : null,
          child: const Text('返回登录'),
        ),
      ],
    );
  }
}
