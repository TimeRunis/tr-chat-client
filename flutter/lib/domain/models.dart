import 'dart:typed_data';

typedef Json = Map<String, dynamic>;

class GroupInfo {
  final String id, title;
  final bool open, joined, pending;
  GroupInfo.fromJson(Json j)
    : id = j['groupId'],
      title = j['title'],
      open = j['joinPolicy'] == 'open',
      joined = j['joined'] == true,
      pending = j['pendingRequestId'] != null;
}

class JoinRequest {
  final String id, groupId, title, state, message, remark;
  final Person applicant;
  final String? membership;
  JoinRequest.fromJson(Json j)
    : id = j['joinRequestId'],
      groupId = j['groupId'],
      title = j['title'] ?? '',
      state = j['state'],
      membership = j['membershipId'],
      message = j['message'] ?? '',
      remark = j['remark'] ?? '',
      applicant = Person(
        j['applicantId'],
        j['applicantName'] ?? '',
        'member',
        j['applicantAvatarUrl'],
      );
  String get label => switch (state) {
    'approved' => '已通过',
    'rejected' => '已拒绝',
    'cancelled' => '已取消',
    _ => '待审批',
  };
}

sealed class ConversationResult {
  const ConversationResult();
  factory ConversationResult.fromJson(Json j) => j['invitationId'] != null
      ? Invitation.fromJson(j)
      : Conversation.fromJson(j);
}

class Invitation extends ConversationResult {
  final String id, roomId, state, inviter, invitee, title;
  final bool group;
  final DateTime? created;
  final String? inviterAvatarUrl;
  Invitation.fromJson(Json j)
    : id = j['invitationId'],
      inviterAvatarUrl = j['inviterAvatarUrl'],
      roomId = j['conversationId'],
      state = j['state'],
      group = j['kind'] == 'group',
      invitee = j['inviteeId'] ?? '',
      title = j['title'] ?? '',
      inviter = j['inviterName'] ?? '用户 ${j['inviterId']}',
      created = DateTime.tryParse(j['createdAt'] ?? '')?.toLocal();
}

const binaryMediaType = 'application/octet-stream';

bool isPhotoshopDocument(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.psd') || lower.endsWith('.psb');
}

class Sticker {
  final String id, mediaType;
  final int size;
  final bool animated;
  Sticker.fromJson(Json j)
    : id = j['stickerId'].toString(),
      mediaType = j['mediaType'],
      size = int.parse(j['size'].toString()),
      animated = j['isAnimated'] == true;

  String get extension => switch (mediaType) {
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    'image/jpeg' => 'jpg',
    'image/bmp' => 'bmp',
    _ => 'png',
  };
}

class Attachment {
  final String id, name, mediaType;
  final String? sha256, sha256Source;
  static final _digestPattern = RegExp(r'^[0-9a-f]{64}$');
  String? get contentHash {
    final value = sha256?.toLowerCase();
    return value != null && _digestPattern.hasMatch(value) ? value : null;
  }

  final int size;
  final bool isAnimated, isInvalid, isSticker;
  static const autoImageLimit = 5 * 1024 * 1024;
  bool get previewOnly => image && size > autoImageLimit;
  bool get autoAnimate => image && isAnimated && !previewOnly;
  const Attachment(
    this.id,
    this.name,
    this.size,
    this.mediaType, {
    this.sha256,
    this.sha256Source,
    this.isAnimated = false,
    this.isInvalid = false,
    this.isSticker = false,
  });
  factory Attachment.fromJson(Json j) => Attachment(
    j['fileId'],
    j['name'],
    int.parse(j['size']),
    j['mediaType'] ?? binaryMediaType,
    sha256: j['sha256'] is String ? j['sha256'] : null,
    sha256Source: j['sha256Source'] is String ? j['sha256Source'] : null,
    isAnimated: j['isAnimated'] == true,
    isInvalid: j['isInvalid'] == true,
    isSticker: j['isSticker'] == true,
  );
  Json toJson() => {
    'fileId': id,
    'name': name,
    'size': '$size',
    'mediaType': mediaType,
    'sha256': ?sha256,
    'sha256Source': ?sha256Source,
    'isAnimated': isAnimated,
    if (isInvalid) 'isInvalid': true,
    if (isSticker) 'isSticker': true,
  };
  bool get image =>
      mediaType.startsWith('image/') && !isPhotoshopDocument(name);
  bool get video => mediaType.startsWith('video/');
  FileCategory get category => image
      ? FileCategory.image
      : video
      ? FileCategory.video
      : FileCategory.file;
  String get preview => isInvalid
      ? '[附件已失效]'
      : isSticker
      ? '[表情]'
      : image
      ? '[图片]'
      : video
      ? '[视频]'
      : '[文件] $name';
}

typedef HistoryPolicy = ({String mode, int? count});
const allHistory = (mode: 'all', count: null);

HistoryPolicy readHistoryPolicy(Json? value) =>
    (mode: value?['mode'] ?? 'all', count: value?['count'] as int?);

extension HistorySettings on HistoryPolicy {
  Json toJson() => {'mode': mode, if (mode == 'last') 'count': count};
}

enum FileCategory { all, image, video, file }

sealed class ForwardSource {
  String get roomId;
  String get messageId;
  int get seq;
  Attachment? get file;
}

extension ForwardPreview on ForwardSource {
  String get forwardText => switch (this) {
    Message m => m.text,
    _ => '',
  };
}

class GroupFile implements ForwardSource {
  @override
  final String roomId, messageId;
  final String senderName;
  final DateTime sent;
  @override
  final int seq;
  @override
  final Attachment file;
  GroupFile.fromMessage(Message m, this.senderName)
    : roomId = m.roomId,
      messageId = m.id,
      sent = m.time,
      seq = m.seq,
      file = m.file!;
  Json toJson() => {
    'conversationId': roomId,
    'messageId': messageId,
    'senderName': senderName,
    'createdAt': sent.toUtc().toIso8601String(),
    'seq': '$seq',
    'file': file.toJson(),
  };
  GroupFile.fromJson(Json j)
    : roomId = j['conversationId'],
      messageId = j['messageId'],
      senderName = j['senderName'],
      sent = DateTime.parse(j['createdAt']).toLocal(),
      seq = int.parse(j['seq']),
      file = Attachment.fromJson(j['file']);
}

typedef GroupFilePage = ({List<GroupFile> items, String? next});

class Person {
  final String id, name, role;
  final String? avatarUrl;
  // Never write transient presence to profile or conversation caches.
  final bool? online;
  const Person(
    this.id,
    this.name, [
    this.role = 'member',
    this.avatarUrl,
    this.online,
  ]);
  Json toJson() => {
    'userId': id,
    'displayName': name,
    'role': role,
    'avatarUrl': ?avatarUrl,
  };
  factory Person.fromJson(Json j) => Person(
    j['userId'],
    j['displayName'],
    j['role'] ?? 'member',
    j['avatarUrl'],
    j['online'],
  );
  String get roleName => switch (role) {
    'owner' => '群主',
    'admin' => '管理员',
    _ => '成员',
  };
}

/// One level only. A reply never embeds the target's own reply or timestamp.
class ReplyPreview {
  const ReplyPreview(
    this.id,
    this.seq,
    this.sender,
    this.changeSeq,
    this.text, {
    this.file,
    this.truncated = false,
    this.recalled = false,
  });
  final String id, sender, text;
  final int seq, changeSeq;
  final Attachment? file;
  final bool truncated, recalled;

  String get preview =>
      recalled ? '[消息已撤回]' : file?.preview ?? (truncated ? '$text…' : text);

  factory ReplyPreview.fromMessage(Message message) {
    final runes = message.recalled
        ? <int>[]
        : message.text.runes.take(201).toList();
    return ReplyPreview(
      message.id,
      message.seq,
      message.sender,
      message.changeSeq,
      String.fromCharCodes(runes.take(200)),
      file: message.recalled ? null : message.file,
      truncated: runes.length > 200,
      recalled: message.recalled,
    );
  }

  factory ReplyPreview.fromJson(Json j) {
    final recalled = j['type'] == 'recalled';
    return ReplyPreview(
      j['messageId'],
      int.parse(j['seq']),
      j['senderId'],
      int.parse(j['changeSeq'] ?? '0'),
      recalled ? '' : j['text'] ?? '',
      file: recalled || j['file'] == null
          ? null
          : Attachment.fromJson(j['file']),
      truncated: !recalled && j['truncated'] == true,
      recalled: recalled,
    );
  }

  Json toJson() => {
    'messageId': id,
    'seq': '$seq',
    'senderId': sender,
    'changeSeq': '$changeSeq',
    'type': recalled
        ? 'recalled'
        : file == null
        ? 'text'
        : 'file',
    'text': text,
    'file': file?.toJson(),
    if (truncated) 'truncated': true,
  };

  ReplyPreview refreshed(Message? source) =>
      !recalled &&
          source != null &&
          source.id == id &&
          source.seq == seq &&
          (source.recalled || source.changeSeq > changeSeq)
      ? ReplyPreview.fromMessage(source)
      : this;
}

class Message implements ForwardSource {
  @override
  String get messageId => id;
  @override
  final Attachment? file;
  final int changeSeq;
  final DateTime? editedAt, recalledAt;
  final String? recalledBy;
  final ReplyPreview? replyTo;
  bool get recalled => recalledAt != null || recalledBy != null;
  // Backfilling a file hash does not increment the message's changeSeq.
  bool addsFileHashTo(Message previous) {
    final next = file;
    final old = previous.file;
    return next != null &&
        old != null &&
        id == previous.id &&
        changeSeq == previous.changeSeq &&
        next.id == old.id &&
        next.isInvalid == old.isInvalid &&
        next.contentHash != null &&
        (old.contentHash == null ||
            (next.sha256Source == 'server' && old.sha256Source != 'server'));
  }

  String get preview => recalled ? '[消息已撤回]' : file?.preview ?? text;
  bool editableBy(String user) => !recalled && file == null && sender == user;
  final String id, sender, clientId, text;
  @override
  final String roomId;
  final DateTime time;
  @override
  final int seq;
  const Message(
    this.id,
    this.roomId,
    this.sender,
    this.clientId,
    this.text,
    this.time,
    this.seq, {
    this.file,
    this.changeSeq = 0,
    this.editedAt,
    this.recalledAt,
    this.recalledBy,
    this.replyTo,
  });
  factory Message.fromJson(Json j) {
    final recalled = j['type'] == 'recalled';
    return Message(
      j['messageId'],
      j['conversationId'],
      j['senderId'],
      j['clientMessageId'],
      recalled ? '' : j['text'] ?? '',
      DateTime.parse(j['createdAt']).toLocal(),
      int.parse(j['seq']),
      file: recalled || j['file'] == null
          ? null
          : Attachment.fromJson(j['file']),
      changeSeq: int.parse(j['changeSeq'] ?? '0'),
      editedAt: recalled || j['editedAt'] == null
          ? null
          : DateTime.parse(j['editedAt']).toLocal(),
      recalledAt: recalled ? DateTime.parse(j['recalledAt']).toLocal() : null,
      recalledBy: j['recalledBy'],
      replyTo: recalled || j['replyTo'] == null
          ? null
          : ReplyPreview.fromJson(j['replyTo']),
    );
  }
  Message withReply(ReplyPreview? preview) => preview == replyTo
      ? this
      : Message(
          id,
          roomId,
          sender,
          clientId,
          text,
          time,
          seq,
          file: file,
          changeSeq: changeSeq,
          editedAt: editedAt,
          recalledAt: recalledAt,
          recalledBy: recalledBy,
          replyTo: preview,
        );
  Json toJson() => {
    'messageId': id,
    'conversationId': roomId,
    'senderId': sender,
    'clientMessageId': clientId,
    'text': text,
    'createdAt': time.toUtc().toIso8601String(),
    'seq': '$seq',
    'type': recalled
        ? 'recalled'
        : file == null
        ? 'text'
        : 'file',
    'changeSeq': '$changeSeq',
    'editedAt': ?editedAt?.toUtc().toIso8601String(),
    'recalledAt': ?recalledAt?.toUtc().toIso8601String(),
    'recalledBy': ?recalledBy,
    'replyTo': ?replyTo?.toJson(),
    'file': file?.toJson(),
  };
}

enum Delivery { uploading, sending, failed }

class PendingFile {
  final String path, name;
  final int size;
  final FileCategory? mediaType;
  String? mime;
  final bool isAnimated;
  // Never serialize pixels into the secure outbox. A restored upload can
  // extract the preview again from the immutable staging file.
  Uint8List? thumbnail;
  String uploadId;
  String? fileId;
  bool attempted;
  double progress = 0;
  PendingFile(
    this.path,
    this.name,
    this.size,
    this.uploadId, {
    this.fileId,
    this.attempted = false,
    this.mime,
    this.isAnimated = false,
    this.mediaType,
  });
  factory PendingFile.fromJson(Json j) => PendingFile(
    j['path'],
    j['name'],
    j['size'],
    j['uploadId'],
    fileId: j['fileId'],
    mime: j['mime'],
    isAnimated: j['isAnimated'] == true,
    mediaType: switch (j['mediaType']) {
      'image' => FileCategory.image,
      'video' => FileCategory.video,
      'file' => FileCategory.file,
      _ => null,
    },
    attempted: true,
  );
  Json toJson() => {
    'path': path,
    'name': name,
    'size': size,
    'uploadId': uploadId,
    'fileId': fileId,
    'mediaType': ?mediaType?.name,
    'mime': ?mime,
    'isAnimated': isAnimated,
  };
}

// Local identity is needed to check the right cache after a retry or restart.
// Only file.id is sent to the server.
class PendingForward implements ForwardSource {
  @override
  final String roomId, messageId;
  final String membership;
  @override
  final int seq;
  @override
  final Attachment file;

  PendingForward(ForwardSource source, this.membership)
    : roomId = source.roomId,
      messageId = source.messageId,
      seq = source.seq,
      file = source.file!;
  PendingForward.fromJson(Json j)
    : roomId = j['roomId'],
      membership = j['membership'],
      messageId = j['messageId'],
      seq = j['seq'],
      file = Attachment.fromJson(j['file']);
  Json toJson() => {
    'roomId': roomId,
    'membership': membership,
    'messageId': messageId,
    'seq': seq,
    'file': file.toJson(),
  };
}

class Outgoing {
  PendingFile? file;
  final ReplyPreview? replyTo;
  // Retain the source for visibility checks even after switching to a cached upload.
  final PendingForward? forward;
  final String? stickerId;
  String get pendingText => stickerId == null ? text : '[表情]';
  bool get serverForward => forward != null && file == null;
  final String roomId, membership, text;
  String clientId;
  final DateTime time;
  Delivery state;
  String? error;
  Outgoing(
    this.roomId,
    this.membership,
    this.clientId,
    this.text,
    this.time, {
    this.state = Delivery.sending,
    this.file,
    this.forward,
    this.stickerId,
    this.replyTo,
  }) : assert(forward == null || text == ''),
       assert(
         stickerId == null || (forward == null && file == null && text == ''),
       );
  factory Outgoing.fromJson(Json j) => Outgoing(
    j['conversationId'],
    j['membershipId'],
    j['clientMessageId'],
    j['text'],
    DateTime.parse(j['time']).toLocal(),
    state: Delivery.failed,
    stickerId: j['stickerId'],
    replyTo: j['replyTo'] == null ? null : ReplyPreview.fromJson(j['replyTo']),
    file: j['upload'] == null ? null : PendingFile.fromJson(j['upload']),
    forward: j['forward'] == null
        ? null
        : PendingForward.fromJson(j['forward']),
  );
  Json get body => {
    'membershipId': membership,
    'clientMessageId': clientId,
    'replyToMessageId': ?replyTo?.id,
    if (stickerId != null) ...{
      'type': 'sticker',
      'stickerId': stickerId,
    } else if (serverForward)
      'sourceFileId': forward!.file.id
    else if (file == null) ...{
      'text': text,
      'type': 'text',
    } else ...{
      'type': 'file',
      'fileId': file!.fileId!,
    },
  };
  Json toJson() => {
    'membershipId': membership,
    'clientMessageId': clientId,
    'text': text,
    if (file != null) 'upload': file!.toJson(),
    if (forward != null) 'forward': forward!.toJson(),
    'stickerId': ?stickerId,
    'replyTo': ?replyTo?.toJson(),
    'conversationId': roomId,
    'time': time.toUtc().toIso8601String(),
  };
}

class Conversation extends ConversationResult {
  final bool readOnly;
  final bool openJoin;
  final Person? peer;
  final String? avatarUrl;
  final HistoryPolicy historyPolicy;
  final String id, membership, title, role;
  final bool group;
  final int latest, visibleFrom, latestChange;
  final DateTime activeAt;
  Message? last;
  int read, unread;
  Conversation.fromJson(Json j)
    : readOnly = j['kind'] == 'direct' && j['readOnly'] == true,
      openJoin = j['joinPolicy'] == 'open',
      id = j['conversationId'],
      peer = j['peer'] == null ? null : Person.fromJson(j['peer']),
      avatarUrl = j['kind'] == 'group' ? j['avatarUrl'] : null,
      historyPolicy = readHistoryPolicy(j['historyPolicy']),
      membership = j['membershipId'],
      title = j['title'] ?? '未命名会话',
      role = j['role'] ?? 'member',
      group = j['kind'] == 'group',
      latest = int.parse(j['latestSeq']),
      latestChange = int.parse(j['latestChangeSeq'] ?? '0'),
      visibleFrom = int.parse(j['visibleFromSeq']),
      activeAt = DateTime.parse(j['lastActivityAt']).toLocal(),
      last = j['lastMessage'] == null
          ? null
          : Message.fromJson(j['lastMessage']),
      read = int.parse(j['readSeq']),
      unread = int.parse(j['unreadCount']);

  bool get owner => role == 'owner';
  // A deleted direct chat has no remote history. Its existing local rows are
  // still accessible under this membership, never under a new one.
  int get localFrom => readOnly ? 1 : visibleFrom;

  Conversation asReadOnly() => Conversation.fromJson({
    ...header,
    'readOnly': true,
    'visibleFromSeq': '${latest + 1}',
    'readSeq': '$latest',
    'unreadCount': '0',
  });

  // Keep the message body exclusively in the separately clearable history.
  Json get header => {
    'peer': ?peer?.toJson(),
    'avatarUrl': ?avatarUrl,
    'conversationId': id,
    'membershipId': membership,
    'title': title,
    'kind': group ? 'group' : 'direct',
    if (readOnly) 'readOnly': true,
    if (group) 'joinPolicy': openJoin ? 'open' : 'approval',
    'role': role,
    'historyPolicy': historyPolicy.toJson(),
    'latestSeq': '$latest',
    'latestChangeSeq': '$latestChange',
    'visibleFromSeq': '$visibleFrom',
    'lastActivityAt': activeAt.toUtc().toIso8601String(),
    'readSeq': '$read',
    'unreadCount': '$unread',
  };
  bool get canManage => owner || role == 'admin';
  bool canRemove(Person target) => canManage && target.role == 'member';
  bool canChangeRole(Person target) => owner && target.role != 'owner';

  bool applyReceipt(Json data) {
    if (data['membershipId'] != membership || data['conversationId'] != id) {
      return false;
    }
    final seq = int.parse(data['readSeq']);
    if (seq <= read) return false;
    read = seq;
    unread = int.parse(data['unreadCount']);
    return true;
  }
}
