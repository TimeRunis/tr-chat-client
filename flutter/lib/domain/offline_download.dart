import 'models.dart';

class OfflineDownload {
  const OfflineDownload({
    required this.id,
    required this.conversationId,
    required this.state,
    required this.queueAhead,
    required this.name,
    required this.mediaType,
    required this.size,
    required this.downloaded,
    required this.uploaded,
    required this.total,
    required this.fileId,
    required this.messageId,
    required this.error,
    required this.createdAt,
    required this.updatedAt,
    required this.sourceHost,
  });

  final String id, conversationId, state, name, mediaType, fileId, messageId;
  final String error, sourceHost;
  final int queueAhead, size, downloaded, uploaded, total;
  final DateTime? createdAt, updatedAt;

  bool get active =>
      const {'queued', 'downloading', 'uploading', 'sending'}.contains(state);
  bool get cancellable => const {'queued', 'downloading'}.contains(state);

  String get label => switch (state) {
    'queued' => '排队中${queueAhead > 0 ? ' · 前面 $queueAhead 项' : ''}',
    'downloading' => '下载中',
    'uploading' => '上传到聊天',
    'sending' => '发送消息',
    'completed' => '已完成',
    'failed' => '失败',
    'cancelled' => '已取消',
    _ => state,
  };

  double get fraction => total > 0
      ? (state == 'uploading' || state == 'sending' ? uploaded : downloaded) /
            total
      : 0;

  factory OfflineDownload.fromJson(Json json) {
    int number(String key) => int.tryParse('${json[key] ?? 0}') ?? 0;
    return OfflineDownload(
      id: '${json['id']}',
      conversationId: '${json['conversationId']}',
      state: json['state'] as String? ?? 'unknown',
      queueAhead: number('queueAheadCount'),
      name: json['name'] as String? ?? '',
      mediaType: json['mediaType'] as String? ?? '',
      size: number('size'),
      downloaded: number('downloadedBytes'),
      uploaded: number('uploadedBytes'),
      total: number('totalBytes'),
      fileId: json['fileId'] as String? ?? '',
      messageId: json['messageId'] as String? ?? '',
      error: json['error'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '')
          ?.toLocal(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '')
          ?.toLocal(),
      sourceHost: json['sourceHost'] as String? ?? '',
    );
  }
}
