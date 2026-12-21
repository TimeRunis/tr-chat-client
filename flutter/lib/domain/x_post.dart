import 'models.dart';

class XPost {
  const XPost(this.text, this.media);

  final String text;
  final List<XPostMedia> media;

  factory XPost.fromJson(Json response) {
    final data = response['data'] is Map<String, dynamic>
        ? response['data'] as Json
        : response;
    final nested =
        data['tweet'] ?? data['post'] ?? data['result'] ?? data['legacy'];
    final body = nested is Map<String, dynamic> ? nested : data;
    String firstText(Json source, Iterable<String> keys) {
      for (final key in keys) {
        final value = source[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }

    var rows = body['media'] ?? body['attachments'] ?? data['media'];
    final extended = body['extended_entities'];
    if (rows == null && extended is Map<String, dynamic>) {
      rows = extended['media'];
    }
    if (rows is Map<String, dynamic>) rows = rows['media'] ?? rows['items'];
    return XPost(
      firstText(body, [
        'text',
        'fullText',
        'full_text',
        'content',
        'body',
        'tweetText',
        'tweet_text',
      ]),
      rows is List
          ? [
              for (final row in rows)
                if (row is Map<String, dynamic>) XPostMedia.fromJson(row),
            ]
          : const [],
    );
  }
}

class XPostMedia {
  const XPostMedia({
    required this.type,
    required this.url,
    required this.previewImageUrl,
    required this.previewProxyUrl,
  });

  final String type;
  final String url;
  final String previewImageUrl;
  final String previewProxyUrl;

  bool get video =>
      type.toLowerCase().contains('video') ||
      const {'animated_gif', 'gif'}.contains(type.toLowerCase());
  String get preview => previewImageUrl.isNotEmpty
      ? previewImageUrl
      : video
      ? ''
      : url;
  String get filenameExtension {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final match = RegExp(r'\.([a-z0-9]{2,5})$').firstMatch(path);
    final extension = match?.group(1);
    const supported = {
      'mp4',
      'm4v',
      'mov',
      'webm',
      'gif',
      'webp',
      'png',
      'jpg',
      'jpeg',
    };
    return extension != null && supported.contains(extension)
        ? extension
        : video
        ? 'mp4'
        : 'jpg';
  }

  factory XPostMedia.fromJson(Json json) {
    String value(Iterable<String> keys) {
      for (final key in keys) {
        final item = json[key];
        if (item is String && item.isNotEmpty) return item;
      }
      return '';
    }

    var url = value([
      'url',
      'downloadUrl',
      'download_url',
      'videoUrl',
      'imageUrl',
    ]);
    final videoInfo = json['video_info'] ?? json['videoInfo'];
    final variants =
        json['variants'] ??
        (videoInfo is Map<String, dynamic> ? videoInfo['variants'] : null);
    if (url.isEmpty && variants is List) {
      final playable = variants.whereType<Json>().where((item) {
        final mime =
            item['contentType'] ?? item['content_type'] ?? item['type'];
        final candidate = item['url'];
        return mime is String &&
            mime.toLowerCase().contains('mp4') &&
            candidate is String &&
            candidate.startsWith('https://');
      }).toList();
      playable.sort(
        (a, b) => (int.tryParse('${b['bitrate'] ?? 0}') ?? 0).compareTo(
          int.tryParse('${a['bitrate'] ?? 0}') ?? 0,
        ),
      );
      if (playable.isNotEmpty && playable.first['url'] is String) {
        url = playable.first['url'] as String;
      }
    }

    return XPostMedia(
      type: value(['type', 'mediaType', 'kind']),
      url: url,
      previewImageUrl: value([
        'previewImageUrl',
        'preview_image_url',
        'thumbnailUrl',
        'thumbnail_url',
        'media_url_https',
        'mediaUrl',
        'poster',
      ]),
      previewProxyUrl: value(['previewProxyUrl', 'preview_proxy_url']),
    );
  }
}
