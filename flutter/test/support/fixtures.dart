import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:tr_chat/data/chat_api.dart';
import 'package:tr_chat/data/file_api.dart';
import 'package:tr_chat/data/device_store.dart';
import 'package:tr_chat/domain/models.dart';
import 'package:tr_chat/domain/offline_download.dart';

class MemoryStore implements DeviceStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

const me = Person('1', '林一', 'owner');
const lin = Person('2', '林夏', 'admin');
const joe = Person('3', '周航');

Json summary({
  String id = '1',
  String membership = 'a',
  String role = 'owner',
  String title = '设计小组',
  bool group = true,
  int latest = 1,
  int unread = 0,
  Message? last,
}) => {
  'conversationId': id,
  'membershipId': membership,
  'latestSeq': '$latest',
  'role': role,
  'title': title,
  'kind': group ? 'group' : 'direct',
  'visibleFromSeq': '1',
  'readSeq': '${latest - unread}',
  'unreadCount': '$unread',
  'lastActivityAt': (last?.time ?? DateTime.now()).toIso8601String(),
  'lastMessage': ?last?.toJson(),
};

class PreviewApi extends ChatApi {
  @override
  late final PreviewFiles files = PreviewFiles(rows: rows);
  @override
  ({Uri uri, Map<String, String> headers}) playback(Attachment file) =>
      (uri: files.paths[file.id]!.uri, headers: <String, String>{});
  @override
  void close() {
    files.close();
    super.close();
  }

  PreviewApi() : super(Uri.parse('https://example.invalid'));
  @override
  Future<({List<OfflineDownload> items, String? next})> offlineDownloads({
    String? before,
    int limit = 50,
  }) async => (items: const <OfflineDownload>[], next: null);

  @override
  Future<Never> connect() async => throw const ChatError('离线预览');
  final rows = <Json>[];
  final messages = <String, List<Message>>{};
  final roster = [me, lin, joe];
  final posted = <String>[];
  bool fail = false;
  Person profile = me;
  @override
  Future<Person> identity() async => profile;
  @override
  Future<Person> deleteAvatar() async =>
      profile = Person(profile.id, profile.name);
  @override
  Future<Conversation> deleteGroupAvatar(Conversation room) async {
    final row = rows.firstWhere(
      (r) =>
          r['conversationId'] == room.id &&
          r['membershipId'] == room.membership,
    );
    row.remove('avatarUrl');
    return Conversation.fromJson(row);
  }

  @override
  Future<Person> renameProfile(String name) async =>
      profile = Person(me.id, name);
  final invitationsData = <Json>[];
  final joinRecords = <Json>[];
  final joins = <String>[];

  @override
  Future<GroupInfo> findGroup(String id) async {
    final row = rows
        .where((r) => r['conversationId'] == id && r['kind'] == 'group')
        .firstOrNull;
    if (row == null && id != '101' && id != '102') {
      throw const ChatError('未找到群聊', 404);
    }
    final pending = joinRecords
        .where(
          (r) =>
              r['groupId'] == id &&
              r['state'] == 'pending' &&
              r['applicantId'] == me.id,
        )
        .firstOrNull;
    return GroupInfo.fromJson({
      'groupId': id,
      'title': row?['title'] ?? (id == '101' ? '城市漫步' : '摄影交流'),
      'joined': row != null,
      'joinPolicy': row?['joinPolicy'] ?? (id == '102' ? 'open' : 'approval'),
      'pendingRequestId': pending?['joinRequestId'],
    });
  }

  @override
  Future<JoinRequest> joinGroup(
    String id,
    String requestId,
    String message,
  ) async {
    joins.add(requestId);
    final group = await findGroup(id);
    if (group.joined || group.pending) throw const ChatError('已提交', 409);
    final item = <String, dynamic>{
      'joinRequestId': '${joinRecords.length + 1}',
      'applicantId': me.id,
      'applicantName': me.name,
      'groupId': id,
      'title': group.title,
      'message': message,
      'state': group.open ? 'approved' : 'pending',
      if (group.open) 'membershipId': 'm$id',
    };
    joinRecords.add(item);
    if (group.open) {
      rows.add(
        summary(
          id: id,
          role: 'member',
          title: group.title,
          membership: 'm$id',
          latest: 0,
        ),
      );
      messages[id] = [];
    }
    return JoinRequest.fromJson(item);
  }

  @override
  Future<List<JoinRequest>> joinRequests(String? groupId) async => joinRecords
      .where(
        (item) => groupId == null
            ? item['applicantId'] == me.id
            : item['groupId'] == groupId && item['state'] == 'pending',
      )
      .map(JoinRequest.fromJson)
      .toList();

  @override
  Future<List<Invitation>> invitations() async =>
      invitationsData.map(Invitation.fromJson).toList();
  @override
  Future<Invitation> decide(String id, bool accept) async {
    final item = invitationsData.firstWhere((i) => i['invitationId'] == id);
    invitationsData.remove(item);
    if (accept) {
      final String room = item['conversationId'];
      rows.add(
        summary(
          id: room,
          membership: 'm$room',
          role: 'member',
          title: item['title'] ?? item['inviterName'],
          group: item['kind'] == 'group',
          latest: 0,
        ),
      );
      messages[room] = [];
    }
    return Invitation.fromJson({
      ...item,
      'state': accept ? 'accepted' : 'declined',
    });
  }

  void populate() {
    final now = DateTime.now();
    invitationsData.addAll([
      for (final (id, kind, name) in [
        ('90', 'direct', '许辰'),
        ('91', 'group', '林夏'),
      ])
        {
          'invitationId': id,
          'conversationId': id,
          'inviterName': name,
          'kind': kind,
          'state': 'pending',
          'createdAt': now.toIso8601String(),
          if (kind == 'group') 'title': '周末徒步',
        },
    ]);
    for (final (i, name) in [
      '设计小组',
      '林夏',
      '产品讨论',
      '周航',
      '陈可',
      '读书会',
      '沈安',
    ].indexed) {
      final group = {0, 2, 5}.contains(i);
      final id = '${i + 1}';
      final content = i == 0
          ? [
              ('2', '早上好，昨天讨论的两版图标都整理好了。'),
              ('2', '我更喜欢第二版，小尺寸下也能看清轮廓。'),
              ('1', '我也选第二版，放在深色背景上看过吗？'),
              ('3', '看过了，边缘的对比度够。'),
              ('3', '下午三点一起过一遍手机端的效果吧。'),
              ('1', '好，我带上两台不同尺寸的手机。'),
              ('2', '那就三点见！'),
            ]
          : [
              (
                group ? '2' : {1: '2', 3: '3', 4: '4', 6: '5'}[i]!,
                [
                  '',
                  '收到，明天见！',
                  '周五之前都可以补充意见',
                  '我把会议室订好了',
                  '晚上去公园散步吗？',
                  '这周读到第三章',
                  '照片挑好了，谢谢你',
                ][i],
              ),
            ];
      final page = messages[id] = [
        for (final (n, (sender, text)) in content.indexed)
          Message(
            '$id-$n',
            id,
            sender,
            'c-$id-$n',
            text,
            now.subtract(
              Duration(minutes: 3 + i * i * 9 + (content.length - n) * 2),
            ),
            n + 1,
          ),
      ];
      rows.add(
        summary(
          id: id,
          membership: 'm$id',
          title: name,
          group: group,
          latest: page.length,
          unread: i == 1 || i == 2 ? 1 : 0,
          last: page.last,
        ),
      );
      if (!group) {
        rows.last['peer'] = {
          'userId': page.last.sender,
          'displayName': name,
          'online': i == 1 || i == 4,
        };
      }
    }
  }

  @override
  Future<List<Json>> list({bool progress = false, List<String>? ids}) async =>
      rows
          .where((r) => ids == null || ids.contains(r['conversationId']))
          .toList();
  @override
  Future<({List<Message> items, bool more})> history(
    String id, {
    int? before,
    int? after,
    int? limit,
  }) async {
    final filtered = (messages[id] ?? <Message>[])
        .where(
          (m) =>
              (after == null || m.seq > after) &&
              (before == null || m.seq < before),
        )
        .toList();
    final size = limit ?? (after == null ? 30 : 100);
    return (
      items: after == null && filtered.length > size
          ? filtered.sublist(filtered.length - size)
          : filtered.take(size).toList(),
      more: filtered.length > size,
    );
  }

  @override
  Future<List<Person>> members(String id) async => roster;

  @override
  Future<({List<Message> items, int? next})> changes(
    String id,
    int after,
  ) async {
    final items = messages[id]!.where((m) => m.changeSeq > after).toList()
      ..sort((a, b) => a.changeSeq.compareTo(b.changeSeq));
    return (items: items, next: null);
  }

  @override
  Future<Message> editMessage(
    Conversation room,
    Message message,
    String text,
  ) async =>
      updateMessage(room, message.id, text: text, expected: message.changeSeq);
  @override
  Future<Message> recallMessage(Conversation room, String id) async =>
      updateMessage(room, id);

  Message updateMessage(
    Conversation room,
    String id, {
    String? text,
    int? expected,
  }) {
    final row = rows.singleWhere((r) => r['conversationId'] == room.id);
    final history = messages[room.id]!;
    final index = history.indexWhere((m) => m.id == id);
    final old = history[index];
    if (expected != null && old.changeSeq != expected) {
      throw const ChatError('conflict', 409, null, 'MESSAGE_CHANGED');
    }
    final change = int.parse(row['latestChangeSeq'] ?? '0') + 1;
    final updated = history[index] = Message(
      old.id,
      old.roomId,
      old.sender,
      old.clientId,
      text ?? '',
      old.time,
      old.seq,
      changeSeq: change,
      editedAt: text == null ? null : DateTime.now(),
      recalledAt: text == null ? DateTime.now() : null,
      recalledBy: text == null ? me.id : null,
    );
    row['latestChangeSeq'] = '$change';
    if (history.last == updated) row['lastMessage'] = updated.toJson();
    if (updated.recalled && old.seq > room.read && room.unread > 0) {
      row['unreadCount'] = '${room.unread - 1}';
    }
    return updated;
  }

  @override
  Future<Json> markRead(Conversation room, int seq) async {
    final data = {
      'conversationId': room.id,
      'membershipId': room.membership,
      'readSeq': '$seq',
      'unreadCount': '0',
    };
    rows.firstWhere((r) => r['conversationId'] == room.id).addAll(data);
    return data;
  }

  @override
  Future<Message> send(Outgoing item) async {
    posted.add(item.clientId);
    if (fail) throw const ChatError('发送失败', 400);
    final page = messages[item.roomId]!;
    Attachment? attachment = files.metadata[item.file?.fileId];
    if (item.stickerId != null) {
      attachment = Attachment(
        ChatApi.newId(),
        'sticker.png',
        300,
        'image/png',
        isSticker: true,
      );
    }
    if (item.serverForward) {
      final source = item.forward!.file;
      final id = ChatApi.newId();
      attachment = Attachment.fromJson({...source.toJson(), 'fileId': id});
      files.metadata[id] = attachment;
      if (files.paths[source.id] case final path?) files.paths[id] = path;
    }
    final sent = Message(
      'm${page.length}',
      item.roomId,
      me.id,
      item.clientId,
      item.text,
      item.time,
      page.length + 1,
      file: attachment,
      replyTo: item.replyTo,
    );
    page.add(sent);
    final row = rows.firstWhere((r) => r['conversationId'] == item.roomId);
    row.addAll(
      summary(
        id: item.roomId,
        membership: item.membership,
        title: row['title'],
        group: row['kind'] == 'group',
        latest: sent.seq,
        last: sent,
      ),
    );
    return sent;
  }

  @override
  Future<Person> lookup(String account) async => lin;
  @override
  Future<ConversationResult> create({
    required String requestId,
    String? peer,
    String? title,
    HistoryPolicy historyPolicy = allHistory,
    bool openJoin = false,
    List<String> members = const [],
  }) async {
    if (peer != null) {
      final row = rows
          .where((entry) => entry['peer']?['userId'] == peer)
          .firstOrNull;
      if (row != null && row['readOnly'] != true) {
        return Conversation.fromJson(row);
      }
      return Invitation.fromJson({
        'kind': 'direct',
        'state': 'pending',
        'invitationId': requestId,
        'conversationId': row?['conversationId'] ?? 'direct-$peer',
        'inviteeId': peer,
      });
    }
    final id = '${rows.length + 1}';
    final row = summary(id: id, title: title!, membership: 'm$id', latest: 0);
    row['historyPolicy'] = historyPolicy.toJson();
    if (openJoin) row['joinPolicy'] = 'open';
    rows.add(row);
    messages[id] = [];
    return Conversation.fromJson(row);
  }

  @override
  Future<GroupFilePage> groupFiles(
    String id,
    FileCategory category,
    String? cursor,
  ) async {
    final items = <GroupFile>[];
    for (final m in messages[id]!.reversed) {
      final f = m.file;
      if (f == null) continue;
      final kind = f.image
          ? FileCategory.image
          : f.video
          ? FileCategory.video
          : FileCategory.file;
      if (category != FileCategory.all && category != kind) continue;
      items.add(
        GroupFile.fromJson({
          'conversationId': id,
          'messageId': m.id,
          'seq': '${m.seq}',
          'senderName': roster.firstWhere((p) => p.id == m.sender).name,
          'createdAt': m.time.toIso8601String(),
          'file': f.toJson(),
        }),
      );
    }
    return (items: items, next: null);
  }

  @override
  Future<void> deleteDirect(Conversation room) async {
    final row = rows
        .where(
          (r) =>
              r['conversationId'] == room.id &&
              r['membershipId'] == room.membership &&
              r['kind'] == 'direct',
        )
        .firstOrNull;
    if (row == null) throw const ChatError('私聊已失效', 403);
    rows.remove(row);
    messages.remove(room.id);
  }

  @override
  Future<void> edit(
    Conversation room,
    String method,
    String suffix, [
    Json? body,
  ]) async {
    if (suffix == '/join-policy' && room.canManage) {
      rows.firstWhere((r) => r['conversationId'] == room.id)['joinPolicy'] =
          body!['joinPolicy'];
      return;
    }
    if (suffix.startsWith('/join-requests/') && room.canManage) {
      final item = joinRecords.singleWhere(
        (r) =>
            r['groupId'] == room.id &&
            r['joinRequestId'] == suffix.split('/').last,
      );
      item['state'] = body!['decision'] == 'approve' ? 'approved' : 'rejected';
      item['remark'] = body['remark'];
      return;
    }
    if (suffix == '/history-policy' && room.owner) {
      rows.firstWhere((r) => r['conversationId'] == room.id)['historyPolicy'] =
          body!['historyPolicy'];
      return;
    }
    throw const ChatError('预览数据仅供展示', 400);
  }
}

class PreviewFiles implements FileApi {
  PreviewFiles({this.rows = const []});
  @override
  Future<void> downloadSticker(Sticker sticker, File target) async {
    final source = paths[sticker.id];
    if (source == null) throw const ChatError('表情不存在', 404);
    await source.copy(target.path);
  }

  final List<Json> rows;
  final avatars = <String, Uint8List>{};
  @override
  Future<Conversation> uploadGroupAvatar(
    Conversation room,
    Uint8List bytes,
  ) async {
    final row = rows.firstWhere(
      (r) =>
          r['conversationId'] == room.id &&
          r['membershipId'] == room.membership,
    );
    final url =
        '/api/v1/conversations/${room.id}/avatar?v=${avatars.length + 1}';
    row['avatarUrl'] = url;
    avatars[url] = bytes;
    return Conversation.fromJson(row);
  }

  @override
  Future<Person> uploadAvatar(Uint8List bytes) async {
    final url = '/api/v1/users/1/avatar?v=${avatars.length + 1}';
    avatars[url] = bytes;
    return Person(me.id, me.name, me.role, url);
  }

  @override
  Future<Uint8List> avatar(String url) async =>
      avatars[url] ?? (throw const ChatError('无头像', 404));
  @override
  Future<Uint8List> thumbnail(String id, CancelToken cancel) async {
    final file = metadata[id];
    if (file != null && file.image && file.size <= 1048576) {
      return paths[id]!.readAsBytes();
    }
    throw const ChatError('无缩略图', 404);
  }

  final metadata = <String, Attachment>{};
  final paths = <String, File>{};
  final owned = <File>{};
  @override
  Future<UploadStatus> upload(
    Outgoing item, {
    required bool check,
    required CancelToken token,
    required void Function(double) progress,
  }) async {
    final picked = item.file!;
    final id = picked.uploadId;
    if (check && !paths.containsKey(id)) throw const ChatError('未找到文件', 404);
    if (!check) {
      final path = File('${Directory.systemTemp.path}/preview-$id');
      owned.add(path);
      await File(picked.path).copy(path.path);
      if (token.isCancelled) throw const ChatError('已取消', 499);
      progress(1);
      final type = switch (picked.name.split('.').last.toLowerCase()) {
        'mp4' || 'mov' || 'webm' => 'video/mp4',
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        'png' => 'image/png',
        _ => 'application/octet-stream',
      };
      metadata[id] = Attachment(
        id,
        picked.name,
        picked.size,
        picked.mime ?? type,
        isAnimated: picked.isAnimated,
      );
      paths[id] = path;
    }
    return (state: 'ready', fileId: id, retryAfter: null);
  }

  @override
  Future<String?> download(
    Attachment file,
    File target,
    CancelToken token,
    void Function(double) progress,
  ) async {
    await paths[file.id]!.copy(target.path);
    progress(1);
    return null;
  }

  @override
  void close() {
    for (final path in owned) {
      if (path.existsSync()) path.deleteSync();
    }
  }
}
