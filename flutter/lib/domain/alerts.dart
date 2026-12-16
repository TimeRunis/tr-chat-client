import 'dart:convert';

import 'models.dart';

enum AlertMode {
  inApp('应用内横幅'),
  system('系统通知'),
  silent('静默通知'),
  off('关闭提醒');

  const AlertMode(this.label);
  final String label;
  bool get external => this == system || this == silent;
}

class AlertSettings {
  const AlertSettings({
    this.mode = AlertMode.system,
    this.direct = true,
    this.groups = true,
    this.preview = false,
    this.background = true,
  });
  final AlertMode mode;
  final bool direct, groups, preview, background;
  bool get keepConnected => background && mode != AlertMode.off;
  bool get refreshOnIOS => keepConnected && mode.external && (direct || groups);

  String encode() => jsonEncode({
    'mode': mode.name,
    'direct': direct,
    'groups': groups,
    'preview': preview,
    'background': background,
  });
  factory AlertSettings.decode(String? value) {
    if (value == null) return const AlertSettings();
    final data = jsonDecode(value) as Json;
    return AlertSettings(
      mode: AlertMode.values.byName(data['mode']),
      direct: data['direct'] == true,
      groups: data['groups'] == true,
      preview: data['preview'] == true,
      background: data['background'] != false,
    );
  }
}

class MessageAlert {
  const MessageAlert(this.title, this.body, this.target);
  final String title, body, target;
  static String route(String account, Conversation room) =>
      jsonEncode([account, room.id, room.membership]);

  static MessageAlert? create(
    AlertSettings settings,
    String account,
    Person me,
    Conversation room,
    Message message, {
    String? sender,
  }) {
    if (message.recalled ||
        settings.mode == AlertMode.off ||
        !(room.group ? settings.groups : settings.direct) ||
        message.sender == me.id ||
        message.roomId != room.id ||
        message.seq <= room.read ||
        message.seq < room.visibleFrom) {
      return null;
    }
    final target = route(account, room);
    if (!settings.preview) return MessageAlert('TR Chat', '你有一条新消息', target);
    final prefix = room.group && sender != null ? '$sender  ' : '';
    final text = '$prefix${message.preview}'
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final body = text.runes.length <= 100
        ? text
        : '${String.fromCharCodes(text.runes.take(100))}…';
    return MessageAlert(room.title, body, target);
  }
}
