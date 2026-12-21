import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.onChanged,
    this.enabled = true,
    this.newPassword = false,
    this.next = false,
    this.label,
  });
  final TextEditingController controller;
  final VoidCallback onSubmit;
  final ValueChanged<String>? onChanged;
  final bool enabled, newPassword, next;
  final String? label;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool hidden = true;
  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    enabled: widget.enabled,
    obscureText: hidden,
    textInputAction: widget.next ? TextInputAction.next : TextInputAction.done,
    onSubmitted: widget.next ? null : (_) => widget.onSubmit(),
    onChanged: widget.onChanged,
    autofillHints: [
      widget.newPassword ? AutofillHints.newPassword : AutofillHints.password,
    ],
    enableSuggestions: false,
    autocorrect: false,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.newPassword ? '密码（至少 8 个字符）' : '密码',
      prefixIcon: const Icon(LucideIcons.lockKeyhole, size: 18),
      suffixIcon: ToolButton(
        hidden ? LucideIcons.eye : LucideIcons.eyeOff,
        hidden ? '显示密码' : '隐藏密码',
        () => setState(() => hidden = !hidden),
        size: 17,
      ),
    ),
  );
}
