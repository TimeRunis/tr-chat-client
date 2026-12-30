import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/chat_api.dart';
import '../data/account_caches.dart';
import '../data/attachment_cache.dart';
import '../data/chat_repository.dart';
import '../data/device_store.dart';
import '../data/saved_login.dart';
import '../data/windows_sessions.dart';
import '../domain/models.dart';
import '../domain/network_settings.dart';
import '../domain/registration.dart';
import 'chat_controller.dart';
import 'update_schedule.dart';

class SessionController extends ChangeNotifier {
  SessionController(
    this.store, {
    ChatApi Function(Uri server, [String? token])? createApi,
    this.cacheDirectory = AttachmentCache.directory,
    this.windows,
  }) : _factory = createApi;
  final WindowsSessions? windows;
  bool _foreground = true;
  void visibility(bool value) {
    _foreground = value;
    chat?.visibility(value);
  }

  bool get _ownsSession => windows?.primary ?? true;
  final Future<Directory?> Function(String key) cacheDirectory;
  final DeviceStore store;
  late final updates = UpdateSchedule(store, network: () => network);
  late final caches = AccountCaches(store, cacheDirectory);
  late final _logins = SavedLogins(store);
  bool _secondaryWindow = false;
  bool get secondaryWindow => _secondaryWindow;
  Future<List<SavedLogin>> savedLogins() async {
    final server = parseServer(address);
    final entries = await _logins.read(server);
    if (secondaryWindow) {
      final value = await store.read(_key);
      if (value != null) {
        final active = jsonDecode(value) as Json;
        if (active['server'] == server.toString()) {
          final account = active['account'] as String?;
          if (account == null) return [];
          final key = accountKey(account);
          entries.removeWhere((e) => accountKey(e.account) == key);
        }
      }
    }
    return entries;
  }

  Future<Map<String, SavedLoginAvatar>> savedLoginAvatars() =>
      _logins.readAvatars(parseServer(address));

  Future<SavedLogin?> savedLogin() async {
    final recent = (await savedLogins()).firstOrNull;
    return recent?.password == null ? null : recent;
  }

  Future<void> forgetLogin(String account, {required bool removeAccount}) =>
      removeAccount
      ? _logins.forget(parseServer(address), account)
      : _logins.changePassword(parseServer(address), account, null);

  final ChatApi Function(Uri server, [String? token])? _factory;
  Uri? _proxy;
  bool _ignoreCertificate = false;
  ChatApi createApi(Uri server, [String? token]) {
    final sameServer = server == network.server;
    return _factory?.call(server, token) ??
        ChatApi(
          server,
          token,
          sameServer ? _proxy : null,
          sameServer && _ignoreCertificate,
        );
  }

  NetworkSettings get network {
    try {
      return NetworkSettings(
        parseServer(address),
        proxy: _proxy,
        ignoreCertificate: _ignoreCertificate,
      );
    } on ChatError {
      return NetworkSettings(parseServer(_defaultAddress));
    }
  }

  Future<RegistrationMode> testConnection(NetworkSettings draft) async {
    final api =
        _factory?.call(draft.server) ??
        ChatApi(draft.server, null, draft.proxy, draft.ignoreCertificate);
    try {
      return await api.registrationMode();
    } finally {
      api.close();
    }
  }

  Future<void> saveNetwork(NetworkSettings next) async {
    if (busy || chat != null) throw const ChatError('请先退出登录再修改连接设置', 400);
    if (await windows?.claimPrimary() ?? true) {
      try {
        await store.write(NetworkSettings.storageKey, next.encode());
      } finally {
        windows?.release();
      }
    }
    address = next.server.toString();
    _proxy = next.proxy;
    _ignoreCertificate = next.ignoreCertificate;
    error = null;
    canRestore = false;
    notifyListeners();
  }

  static String get _defaultAddress =>
      Platform.isAndroid ? 'http://10.0.2.2:8080' : 'http://127.0.0.1:8080';
  static const _key = 'trchat.session';
  String address = const String.fromEnvironment(
    'TR_CHAT_URL',
    defaultValue: '',
  );
  String? error;
  bool busy = true, canRestore = false, restoring = true;
  ChatController? chat;

  String _occupied(Json device) {
    final account = device['account'];
    if (account != null) return '当前已登录账号 $account，请使用其他账号登录';
    return '当前已登录账号 ${device['displayName'] ?? '用户'} · ${device['user']}，请在原窗口重新登录一次后再添加其他账号';
  }

  Future<void> restore() async {
    if (chat != null || (canRestore && busy)) return;
    restoring = true;
    busy = true;
    error = null;
    notifyListeners();
    ChatApi? client;
    try {
      if (address.isEmpty) address = _defaultAddress;
      await caches.load();
      final config = await store.read(NetworkSettings.storageKey);
      if (config != null) {
        final saved = NetworkSettings.decode(config);
        address = saved.server.toString();
        _proxy = saved.proxy;
        _ignoreCertificate = saved.ignoreCertificate;
      }
      final primary = await windows?.claimPrimary() ?? true;
      _secondaryWindow = !primary;
      final raw = await store.read(_key);
      if (raw == null) return;
      final device = jsonDecode(raw) as Json;
      if (!primary) {
        canRestore = false;
        error = _occupied(device);
        return;
      }
      // A stored login can only be restored against its original endpoint.
      if (address != device['server']) {
        _proxy = null;
        _ignoreCertificate = false;
      }
      address = device['server'];
      final login = device['account'] as String?;
      if (windows != null &&
          login != null &&
          !await windows!.claimAccount(parseServer(address), login)) {
        canRestore = false;
        error = _occupied(device);
        return;
      }
      if (config == null) {
        // Keep the previous endpoint after an upgraded login signs out.
        try {
          await store.write(NetworkSettings.storageKey, network.encode());
        } on Exception {
          // Migrating the preference must not prevent offline access.
        }
      }
      final String token = device['token'],
          id = device['user'],
          key = device['queue'];
      if (token.isEmpty || id.isEmpty || key.isEmpty) {
        throw const FormatException();
      }
      client = createApi(parseServer(address), token);
      final saved = caches.accounts
          .where((a) => a.key == key && a.id == id && a.server == address)
          .firstOrNull;
      final user = Person(id, saved?.name ?? device['displayName'] ?? '用户 $id');
      final account = await caches.register(address, user, legacyKey: key);
      await _start(client, user, account, login: login, restoreLocal: true);
    } on ChatError catch (e) {
      canRestore = e.status != 401;
      error = e.message;
      if (!canRestore) {
        try {
          await store.write(_key, null);
        } catch (_) {
          error = '登录已过期，无法清理本机记录';
        }
      }
    } catch (_) {
      error = '读取设备登录信息失败，请重新登录';
    } finally {
      if (chat == null) {
        client?.close();
        windows?.release();
      }
      restoring = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> login(
    String server,
    String account,
    String password, {
    String? failureHint,
    bool remember = false,
  }) async {
    if (busy || chat != null) return;
    error = null;
    busy = true;
    notifyListeners();
    ChatApi? client;
    try {
      final uri = parseServer(server);
      address = uri.toString();
      if (windows != null) {
        _secondaryWindow = !await windows!.claimPrimary();
        if (_secondaryWindow) {
          final raw = await store.read(_key);
          if (raw != null) {
            final active = jsonDecode(raw) as Json;
            // Older credentials have no account name to compare before POST.
            if (active['server'] == address && active['account'] == null) {
              error = _occupied(active);
              return;
            }
          }
        }
        if (!await windows!.claimAccount(uri, account)) {
          error = '当前已登录账号 ${account.trim()}，请使用其他账号登录';
          return;
        }
      }
      client = createApi(uri);
      final result = await client.login(account.trim(), password);
      if (windows != null) await caches.load();
      final accountCache = await caches.register(address, result.user);
      // All windows can remember their own account. Only the primary window
      // owns the restorable session token and connection settings.
      await _logins.save(
        uri,
        account,
        remember ? password : null,
        primary: _ownsSession,
      );
      if (_ownsSession) {
        await store.write(
          _key,
          jsonEncode({
            'server': address,
            'user': result.user.id,
            'displayName': result.user.name,
            'account': account.trim(),
            'queue': accountCache.key,
            'token': result.token,
          }),
        );
      }
      await _start(client, result.user, accountCache, login: account.trim());
      unawaited(_cacheLoginAvatar(uri, account.trim(), result.user, client));
    } on ChatError catch (e) {
      error = e.message;
    } catch (_) {
      error = '无法保存登录信息，请检查设备安全存储';
    } finally {
      if (failureHint != null && error != null) error = '$failureHint$error';
      if (chat == null) {
        client?.close();
        windows?.release();
      }
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _cacheLoginAvatar(
    Uri server,
    String account,
    Person user,
    ChatApi client,
  ) async {
    final url = user.avatarUrl;
    if (url == null) {
      await _logins.saveAvatar(server, account, null, null);
      return;
    }
    Uint8List? bytes;
    try {
      bytes = await client.files
          .avatar(url)
          .timeout(const Duration(seconds: 5));
    } on Exception {
      // Keep the URL and refresh the bytes on a later successful login.
    }
    try {
      await _logins.saveAvatar(server, account, url, bytes);
    } on Exception {
      // Avatar caching must never affect an already successful login.
    }
  }

  Future<void> _start(
    ChatApi api,
    Person user,
    CachedAccount account, {
    required String? login,
    bool restoreLocal = false,
  }) async {
    final key = account.key;
    final outbox = Outbox(store, key);
    await outbox.restore();
    canRestore = false;
    final directory = await cacheDirectory(key);
    final repo = ChatRepository(
      api,
      user,
      outbox,
      cache: directory == null ? null : AttachmentCache(directory, api.files),
      accounts: caches,
    );
    caches.bind(account, repo.cache);
    final controller = ChatController(
      repo,
      () => signOut(expired: true),
      restoreLocal: restoreLocal,
      onPasswordChanged: (password) async {
        if (login != null) {
          await _logins.changePassword(
            parseServer(account.server),
            login,
            password,
          );
        }
      },
    );
    repo.restore();
    await repo.optimization.prepare();
    await controller.appearance.restore();
    await controller.performance.restore();
    await controller.alerts.restore();
    if (!restoreLocal) {
      repo.me = user;
      repo.cache?.workspace.saveProfile(user);
    }
    chat = controller;
    controller.visibility(_foreground);
    controller.start();
  }

  Future<void> signOut({bool expired = false}) async {
    final old = chat;
    if (old == null) return;
    chat = null;
    busy = true;
    canRestore = false;
    error = expired ? '登录已过期，请重新登录' : null;
    old.stop();
    caches.detach();
    notifyListeners();
    try {
      if (_ownsSession) await store.write(_key, null);
      await old.alerts.stop();
      await old.repo.cache?.close();
    } catch (_) {
      error = '无法清除本机登录凭据，请检查设备存储';
    }
    try {
      if (!expired) {
        await old.repo.api.logout().timeout(const Duration(seconds: 4));
      }
    } catch (_) {
      error = '无法连接服务器，已在本机退出';
    } finally {
      old.dispose();
      windows?.release();
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    chat?.dispose();
    windows?.release();
    super.dispose();
  }
}
