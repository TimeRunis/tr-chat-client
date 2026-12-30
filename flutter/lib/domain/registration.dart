import 'dart:convert';

import 'package:unorm_dart/unorm_dart.dart' as unicode;

enum RegistrationMode { open, invite, closed }

String accountKey(String account) => unicode
    .nfc(account.trim())
    .replaceAllMapped(RegExp('[A-Z]'), (m) => m[0]!.toLowerCase());

class Registration {
  Registration({
    required String account,
    required this.password,
    String displayName = '',
    String inviteCode = '',
  }) : account = account.trim(),
       displayName = displayName.trim(),
       inviteCode = inviteCode.trim();

  final String account, password, displayName, inviteCode;
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  String? validate(RegistrationMode mode) {
    if (mode == RegistrationMode.closed) return '注册已关闭，请联系管理员';
    if (account.isEmpty) return '请填写账号';
    if (_control.hasMatch(account)) return '账号不能包含控制字符';
    if (utf8.encode(account).length > 128 ||
        utf8.encode(unicode.nfc(account)).length > 128) {
      return '账号不能超过 128 个 UTF-8 字节';
    }
    if (_control.hasMatch(displayName)) return '显示名称不能包含控制字符';
    if (utf8.encode(displayName).length > 256) {
      return '显示名称不能超过 256 个 UTF-8 字节';
    }
    if (password.runes.length < 8) return '密码至少需要 8 个字符';
    if (utf8.encode(password).length > 1024) return '密码不能超过 1024 个 UTF-8 字节';
    if (mode == RegistrationMode.invite && inviteCode.isEmpty) return '请填写邀请码';
    return null;
  }

  Map<String, String> body(RegistrationMode mode) => {
    'account': account,
    'password': password,
    if (displayName.isNotEmpty) 'displayName': displayName,
    if (mode == RegistrationMode.invite) 'inviteCode': inviteCode,
  };
}
