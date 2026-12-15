import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/chat_api.dart';
import '../domain/registration.dart';
import 'session_controller.dart';

/// Only the latest server selection may change the registration form.
class RegistrationController extends ChangeNotifier {
  RegistrationController(this.session);
  final SessionController session;
  RegistrationMode? mode;
  String? error;
  String? checkError;
  bool checking = false, submitting = false, editing = false;
  int waitSeconds = 0;
  Timer? _delay, _cooldown;
  ChatApi? _probe;
  Uri? _server;
  bool _disposed = false;

  void check(String address, {bool debounce = false, bool openForm = false}) {
    if (submitting || _disposed) return;
    final wasClosed =
        mode == RegistrationMode.closed && address == _server?.toString();
    _delay?.cancel();
    _probe?.close();
    _probe = null;
    checking = true;
    checkError = null;
    error = null;
    mode = null;
    notifyListeners();
    if (debounce) {
      _delay = Timer(
        const Duration(milliseconds: 500),
        () => _fetch(address, openForm, wasClosed),
      );
    } else {
      _fetch(address, openForm, wasClosed);
    }
  }

  Future<void> _fetch(String address, bool openForm, bool wasClosed) async {
    final Uri uri;
    try {
      uri = parseServer(address);
    } on ChatError catch (e) {
      checking = false;
      checkError = e.message;
      notifyListeners();
      return;
    }
    if (uri != _server) {
      _cooldown?.cancel();
      waitSeconds = 0;
    }
    _server = uri;
    final client = _probe = session.createApi(uri);
    try {
      final next = await client.registrationMode();
      if (_probe != client) return;
      mode = next;
      editing = openForm && next != RegistrationMode.closed;
    } on ChatError catch (e) {
      if (_probe != client) return;
      if (wasClosed) mode = RegistrationMode.closed;
      checkError = e.status == 404 ? '此服务暂不支持自主注册' : '无法获取注册方式';
      if (e.retryAfter != null) _wait(e.retryAfter!);
    } finally {
      client.close();
      if (_probe == client) {
        _probe = null;
        checking = false;
        notifyListeners();
      }
    }
  }

  void back() {
    if (submitting) return;
    editing = false;
    error = null;
    notifyListeners();
  }

  void _wait(Duration delay) {
    _cooldown?.cancel();
    waitSeconds = delay.inSeconds;
    if (waitSeconds <= 0) return;
    _cooldown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (--waitSeconds <= 0) timer.cancel();
      notifyListeners();
    });
  }

  Future<void> submit(Registration form) async {
    final selected = mode;
    final server = _server;
    if (!editing ||
        submitting ||
        checking ||
        waitSeconds > 0 ||
        server == null ||
        selected == null ||
        selected == RegistrationMode.closed) {
      return;
    }
    error = form.validate(selected);
    if (error != null) {
      notifyListeners();
      return;
    }
    submitting = true;
    notifyListeners();
    final client = session.createApi(server);
    bool refresh = false;
    try {
      String hint = '账号已创建，请直接登录。';
      try {
        await client.register(form, selected);
      } on ChatError catch (e) {
        if (_disposed) return;
        if (e.status == 0) {
          // A lost reply may mean the final invite use has already been spent.
          hint = '注册结果未确认，请先尝试登录。';
        } else {
          switch (e.code) {
            case 'INVITE_REQUIRED':
              mode = RegistrationMode.invite;
              error = '请填写邀请码';
            case 'INVITE_INVALID':
              mode = RegistrationMode.invite;
              error = '邀请码无效或已用完，请向管理员申请新码';
            case 'INVITE_FORMAT':
              mode = RegistrationMode.invite;
              error = '请填写 CODE 列中的 26 位邀请码原码';
            case 'REGISTRATION_CLOSED':
              mode = RegistrationMode.closed;
              editing = false;
              refresh = true;
            case 'ACCOUNT_EXISTS':
              error = '账号已存在，请直接登录或换一个账号';
            case 'INVALID_REQUEST':
              error = '请检查账号、显示名称和密码格式';
            case 'SERVICE_BUSY':
              error = '服务繁忙，请稍后重试';
            default:
              error = e.message;
          }
          if (e.retryAfter != null) _wait(e.retryAfter!);
          return;
        }
      }
      if (_disposed) return;
      await session.login(
        server.toString(),
        form.account,
        form.password,
        failureHint: hint,
      );
      editing = false;
    } finally {
      client.close();
      submitting = false;
      if (!_disposed) {
        if (refresh) {
          check(server.toString());
        } else {
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _delay?.cancel();
    _cooldown?.cancel();
    _probe?.close();
    _probe = null;
    super.dispose();
  }
}
