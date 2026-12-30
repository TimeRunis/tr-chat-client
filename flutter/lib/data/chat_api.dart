import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../domain/models.dart';
import '../domain/offline_download.dart';
import '../domain/registration.dart';
import '../domain/x_post.dart';
import 'file_api.dart';
import 'network_client.dart';

class ChatError implements Exception {
  final String message;
  final int status;
  final Duration? retryAfter;
  final String? code;
  const ChatError(this.message, [this.status = 0, this.retryAfter, this.code]);
  bool get transient => status == 0 || status == 429 || status >= 500;
  @override
  String toString() => message;
}

Uri parseServer(String address) {
  final uri = Uri.tryParse(address.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port > 65535 ||
      uri.port == 0) {
    throw const ChatError('请输入有效的 HTTP 或 HTTPS 服务地址', 400);
  }
  return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
}

class ChatApi {
  // The server allocates a session slot per build type, independent of window size.
  static String get deviceType => nativeDeviceType(
    mobileOS: Platform.isAndroid || Platform.isIOS,
    variant: const String.fromEnvironment(
      'TR_CHAT_DEVICE_TYPE',
      defaultValue: 'mobile',
    ),
  );

  static String nativeDeviceType({
    required bool mobileOS,
    required String variant,
  }) {
    if (!mobileOS) return 'desktop';
    return switch (variant.trim().toLowerCase()) {
      'tablet' => 'tablet',
      'mobile' || '' => 'mobile',
      _ => throw const ChatError('客户端设备类型无效，请使用手机版或平板版', 400),
    };
  }

  final Uri server;
  final Uri? proxy;
  final bool ignoreCertificate;
  final HttpClient _client;
  String? _token;
  ChatApi(
    this.server, [
    this._token,
    this.proxy,
    this.ignoreCertificate = false,
  ]) : _client = networkClient(
         server,
         proxy: proxy,
         ignoreCertificate: ignoreCertificate,
       )..connectionTimeout = const Duration(seconds: 8);
  static const _uuid = Uuid();
  FileApi? _files;
  FileApi get files => _files ??= FileApi(
    server,
    () => _headers,
    proxy: proxy,
    ignoreCertificate: ignoreCertificate,
  );
  void close() {
    _files?.close();
    _client.close(force: true);
  }

  Map<String, String> get _headers => {
    if (_token != null) 'Authorization': 'Bearer $_token',
  };
  Uri _uri(String path, [Map<String, String>? params]) =>
      server.replace(path: '${server.path}$path', queryParameters: params);

  Future<Json> _request(
    String method,
    String path, {
    Json? body,
    Map<String, String>? params,
    bool enveloped = true,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    HttpClientRequest? req;
    Future<Json> run() async {
      final request = await _client.openUrl(
        method,
        _uri('/api/v1$path', params),
      );
      req = request;
      request.followRedirects = false;
      _headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close();
      final payload = await utf8.decoder.bind(response).join();
      Json result;
      try {
        result = jsonDecode(payload) as Json;
      } on Object {
        if (response.statusCode == 401) {
          throw const ChatError('登录已过期，请重新登录', 401);
        }
        if (response.statusCode >= 500) {
          throw ChatError('无法连接到服务器', response.statusCode);
        }
        rethrow;
      }
      if (response.statusCode != 200 && response.statusCode != 202) {
        final delay = int.tryParse(response.headers.value('retry-after') ?? '');
        throw ChatError(
          result['message'] ?? '请求失败',
          response.statusCode,
          delay == null ? null : Duration(seconds: delay),
          result['code'] as String?,
        );
      }
      return enveloped ? result['data'] as Json : result;
    }

    try {
      return await run().timeout(timeout);
    } on ChatError {
      rethrow;
    } on TimeoutException {
      req?.abort();
      throw const ChatError('连接超时，请检查网络后重试');
    } on HandshakeException {
      throw const ChatError('无法验证服务器证书，请检查服务地址', 400);
    } on IOException {
      throw const ChatError('无法连接服务器，请检查地址和网络');
    } on StateError {
      throw const ChatError('连接已关闭');
    } on FormatException {
      throw const ChatError('服务器响应格式不正确，请检查地址', 400);
    } on TypeError {
      throw const ChatError('服务接口与当前版本不兼容', 400);
    }
  }

  Future<List<String>> githubProxies() async {
    final response = await _request(
      'GET',
      '/github-proxies',
      timeout: const Duration(seconds: 5),
    );
    final items = response['items'];
    if (items is! List) throw const ChatError('更新代理站列表格式不正确');
    return items.whereType<String>().toList();
  }

  Future<RegistrationMode> registrationMode() async {
    final response = await _request('GET', '/registration');
    return switch (response['mode']) {
      'invite' => RegistrationMode.invite,
      'open' => RegistrationMode.open,
      'closed' => RegistrationMode.closed,
      _ => throw const ChatError('无法识别服务器的注册方式', 400),
    };
  }

  Future<void> register(Registration form, RegistrationMode mode) async {
    final error = form.validate(mode);
    if (error != null) throw ChatError(error, 400);
    await _request('POST', '/register', body: form.body(mode));
  }

  Future<({Person user, String token})> login(
    String account,
    String password,
  ) async {
    if (utf8.encode(account).length > 128) {
      throw const ChatError('账号不能超过 128 个 UTF-8 字节', 400);
    }
    if (utf8.encode(password).length > 1024) {
      throw const ChatError('密码不能超过 1024 个 UTF-8 字节', 400);
    }
    final j = await _request(
      'POST',
      '/session',
      body: {
        'account': account,
        'password': password,
        'deviceName': 'TR Chat · ${Platform.operatingSystem}',
        'deviceType': deviceType,
      },
    );
    if (j['token'] is! String) throw const ChatError('服务器未返回设备凭证', 400);
    _token = j['token'];
    return (user: Person.fromJson(j), token: _token!);
  }

  Future<Person> identity() async =>
      Person.fromJson(await _request('GET', '/session'));
  Future<Person> deleteAvatar() async =>
      Person.fromJson(await _request('DELETE', '/users/me/avatar'));

  Future<void> deleteDirect(Conversation room) async {
    if (room.group) throw const ChatError('只能删除私聊', 400);
    final result = await _request(
      'DELETE',
      '/conversations/${room.id}/direct',
      params: {'membershipId': room.membership},
    );
    if (result['conversationId'] != room.id ||
        result['membershipId'] != room.membership ||
        result['active'] != false) {
      throw const ChatError('删除结果与当前私聊不符，请刷新会话', 409);
    }
  }

  Future<Conversation> deleteGroupAvatar(Conversation room) async =>
      Conversation.fromJson(
        await _request(
          'DELETE',
          '/conversations/${room.id}/avatar',
          params: {'membershipId': room.membership},
        ),
      );
  Future<void> logout() async {
    await _request('DELETE', '/session');
  }

  Future<Person> lookup(String id) async {
    try {
      return Person.fromJson(
        await _request('GET', '/users/${Uri.encodeComponent(id)}'),
      );
    } on ChatError catch (e) {
      if (e.status == 404) throw const ChatError('找不到此用户 ID', 404);
      rethrow;
    }
  }

  Future<Person> renameProfile(String name) async => Person.fromJson(
    await _request('PATCH', '/users/me', body: {'displayName': name}),
  );

  Future<void> changePassword(String current, String next) async {
    if (next.runes.length < 8 || utf8.encode(next).length > 1024) {
      throw const ChatError('新密码至少需要 8 个字符且不超过 1024 个 UTF-8 字节', 400);
    }
    await _request(
      'PUT',
      '/users/me/password',
      body: {'currentPassword': current, 'newPassword': next},
    );
  }

  Future<XPost> resolveXPost(String url) async => XPost.fromJson(
    await _request(
      'GET',
      '/x/posts',
      params: {'url': url.trim()},
      enveloped: false,
      timeout: const Duration(seconds: 25),
    ),
  );

  Future<OfflineDownload> createOfflineDownload(
    Conversation room,
    String url, {
    String? name,
  }) async => OfflineDownload.fromJson(
    await _request(
      'POST',
      '/offline-downloads',
      body: {
        'url': url,
        'conversationId': room.id,
        'membershipId': room.membership,
        if (name != null && name.isNotEmpty) 'name': name,
      },
    ),
  );

  Future<OfflineDownload> cancelOfflineDownload(String id) async =>
      OfflineDownload.fromJson(
        await _request('DELETE', '/offline-downloads/$id'),
      );

  Future<({List<OfflineDownload> items, String? next})> offlineDownloads({
    String? before,
    int limit = 50,
  }) async {
    final page = await _request(
      'GET',
      '/offline-downloads',
      params: {'limit': '$limit', 'before': ?before},
    );
    final next = page['hasMore'] == true ? page['nextCursor'] as String? : null;
    return (
      items: (page['items'] as List)
          .cast<Json>()
          .map(OfflineDownload.fromJson)
          .toList(),
      next: next == before || next == '' ? null : next,
    );
  }

  ({Uri uri, Map<String, String> headers}) xPreview(String address) {
    final target = Uri.parse(address);
    return (
      uri: target.hasScheme
          ? target
          : server.replace(
              path: '${server.path}${target.path}',
              query: target.hasQuery ? target.query : null,
            ),
      headers: target.hasScheme ? const {} : _headers,
    );
  }

  Future<Sticker> addSticker(String sourceFileId) async {
    try {
      return Sticker.fromJson(
        await _request(
          'POST',
          '/stickers',
          body: {'sourceFileId': sourceFileId},
        ),
      );
    } on ChatError catch (e) {
      throw switch (e.code) {
        'STICKER_LIMIT' => const ChatError('已到收藏上限，请先删除部分表情', 409),
        'STICKER_TOO_LARGE' => const ChatError('图片超过表情收藏大小限制', 413),
        'STICKER_FORMAT' => const ChatError('不支持收藏此图片格式', 415),
        _ => e,
      };
    }
  }

  Future<List<Sticker>> stickers() async {
    final items = <String, Sticker>{};
    String? cursor;
    final seen = <String>{};
    do {
      final page = await _request(
        'GET',
        '/stickers',
        params: {'limit': '30', 'cursor': ?cursor},
      );
      for (final row in (page['items'] as List).cast<Json>()) {
        final sticker = Sticker.fromJson(row);
        items[sticker.id] = sticker;
      }
      cursor = page['hasMore'] == true ? page['nextCursor'] : null;
    } while (cursor != null && cursor.isNotEmpty && seen.add(cursor));
    return items.values.toList();
  }

  Future<void> removeStickers(List<String> ids) async {
    if (ids.isEmpty) return;
    await _request('POST', '/stickers/batch-delete', body: {'stickerIds': ids});
  }

  Future<List<Invitation>> invitations() async {
    final items = <Invitation>[];
    String? cursor;
    do {
      final page = await _request(
        'GET',
        '/invitations',
        params: {'limit': '100', 'cursor': ?cursor},
      );
      items.addAll(
        (page['items'] as List).cast<Json>().map(Invitation.fromJson),
      );
      cursor = page['hasMore'] == true ? page['nextCursor'] : null;
    } while (cursor != null && cursor.isNotEmpty);
    return items;
  }

  Future<Invitation> decide(String id, bool accept) async =>
      Invitation.fromJson(
        await _request(
          'PUT',
          '/invitations/$id',
          body: {'decision': accept ? 'accept' : 'decline'},
        ),
      );

  Future<GroupInfo> findGroup(String id) async =>
      GroupInfo.fromJson(await _request('GET', '/groups/$id'));

  Future<JoinRequest> joinGroup(
    String id,
    String requestId,
    String message,
  ) async => JoinRequest.fromJson(
    await _request(
      'POST',
      '/groups/$id/join',
      body: {
        'clientRequestId': requestId,
        if (message.isNotEmpty) 'message': message,
      },
    ),
  );

  Future<List<JoinRequest>> joinRequests(String? groupId) async {
    final results = <JoinRequest>[];
    String? cursor;
    do {
      final page = await _request(
        'GET',
        groupId == null
            ? '/join-requests'
            : '/conversations/$groupId/join-requests',
        params: {'limit': '100', 'cursor': ?cursor},
      );
      results.addAll(
        (page['items'] as List).cast<Json>().map(JoinRequest.fromJson),
      );
      final String? next = page['hasMore'] == true ? page['nextCursor'] : null;
      if (next == cursor) break;
      cursor = next;
    } while (cursor != null && cursor.isNotEmpty);
    return results;
  }

  Future<ConversationResult> create({
    required String requestId,
    String? peer,
    String? title,
    HistoryPolicy historyPolicy = allHistory,
    bool openJoin = false,
    List<String> members = const [],
  }) async => ConversationResult.fromJson(
    await _request(
      'POST',
      '/conversations',
      body: {
        'clientRequestId': requestId,
        'kind': peer == null ? 'group' : 'direct',
        'peerId': ?peer,
        if (peer == null) ...{
          'title': title,
          'memberIds': members,
          'historyPolicy': historyPolicy.toJson(),
          if (openJoin) 'joinPolicy': 'open',
        },
      },
    ),
  );
  static String newId() => _uuid.v4();
  ({Uri uri, Map<String, String> headers}) playback(Attachment file) =>
      (uri: _uri('/api/v1/files/${file.id}/content'), headers: _headers);

  Future<GroupFilePage> groupFiles(
    String id,
    FileCategory category,
    String? cursor,
  ) async {
    final page = await _request(
      'GET',
      '/conversations/$id/files',
      params: {'category': category.name, 'limit': '30', 'cursor': ?cursor},
    );
    final String? next = page['hasMore'] == true ? page['nextCursor'] : null;
    return (
      items: (page['items'] as List)
          .cast<Json>()
          .map(GroupFile.fromJson)
          .toList(),
      next: next == cursor || next == '' ? null : next,
    );
  }

  Future<List<Json>> list({bool progress = false, List<String>? ids}) async {
    final result = <Json>[];
    String? cursor;
    do {
      final page = await _request(
        'GET',
        progress ? '/sync/conversations' : '/conversations',
        params: {
          'limit': '100',
          if (ids != null) 'ids': ids.join(','),
          'cursor': ?cursor,
        },
      );
      result.addAll((page['items'] as List).cast<Json>());
      cursor = page['hasMore'] == true ? page['nextCursor'] : null;
    } while (cursor != null && ids == null);
    return result;
  }

  Future<({List<Message> items, bool more})> history(
    String id, {
    int? before,
    int? after,
    int? limit,
  }) async {
    final page = await _request(
      'GET',
      '/conversations/$id/messages',
      params: {
        if (before != null) 'beforeSeq': '$before',
        if (after != null) 'afterSeq': '$after',
        'limit': '${limit ?? (after == null ? 30 : 100)}',
      },
    );
    return (
      items: (page['items'] as List)
          .cast<Json>()
          .map(Message.fromJson)
          .toList(),
      more: page['hasMore'] == true,
    );
  }

  Future<Message> editMessage(
    Conversation room,
    Message message,
    String text,
  ) async => Message.fromJson(
    await _request(
      'PATCH',
      '/conversations/${room.id}/messages/${message.id}',
      body: {
        'membershipId': room.membership,
        'text': text,
        'expectedChangeSeq': '${message.changeSeq}',
      },
    ),
  );

  Future<Message> recallMessage(Conversation room, String id) async =>
      Message.fromJson(
        await _request(
          'POST',
          '/conversations/${room.id}/messages/$id/recall',
          body: {'membershipId': room.membership},
        ),
      );

  Future<({List<Message> items, int? next})> changes(
    String id,
    int after,
  ) async {
    final page = await _request(
      'GET',
      '/conversations/$id/messages/changes',
      params: {'afterChangeSeq': '$after', 'limit': '100'},
    );
    final more = page['hasMore'] == true;
    final cursor = int.tryParse(page['nextCursor'] ?? '');
    if (more && (cursor == null || cursor <= after)) {
      throw const ChatError('消息变更分页异常，请重试', 409);
    }
    return (
      items: (page['items'] as List)
          .cast<Json>()
          .map(Message.fromJson)
          .toList(),
      next: more ? cursor : null,
    );
  }

  Future<Message> send(Outgoing item) async => Message.fromJson(
    await _request(
      'POST',
      '/conversations/${item.roomId}/messages${item.serverForward ? '/forward' : ''}',
      body: item.body,
    ),
  );
  Future<Json> markRead(Conversation room, int seq) => _request(
    'PUT',
    '/conversations/${room.id}/read',
    body: {'membershipId': room.membership, 'readSeq': '$seq'},
  );
  Future<List<Person>> members(String id) async {
    final page = await _request('GET', '/conversations/$id/members');
    return (page['items'] as List).cast<Json>().map(Person.fromJson).toList();
  }

  Future<void> edit(
    Conversation room,
    String method,
    String suffix, [
    Json? body,
  ]) async {
    final identity = {'membershipId': room.membership};
    await _request(
      method,
      '/conversations/${room.id}$suffix',
      params: method == 'DELETE' ? identity : null,
      body: method == 'DELETE' ? null : {...identity, ...?body},
    );
  }

  Future<WebSocket> connect() async {
    final url = _uri('/ws/v1')
        .replace(scheme: server.scheme == 'https' ? 'wss' : 'ws');
    // A stalled upgrade must be cancellable without killing HTTP sync.
    final handshake = networkClient(
      server,
      proxy: proxy,
      ignoreCertificate: ignoreCertificate,
    )..connectionTimeout = const Duration(seconds: 8);
    try {
      final ws = await WebSocket.connect(
        url.toString(),
        headers: _headers,
        customClient: handshake,
      ).timeout(const Duration(seconds: 12));
      ws.pingInterval = const Duration(seconds: 25);
      return ws;
    } finally {
      // On success dart:io has detached the upgraded socket.
      handshake.close(force: true);
    }
  }
}
