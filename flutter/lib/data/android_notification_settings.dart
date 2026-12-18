import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

enum NotificationPage { app, channel, battery, dnd }

/// Keep the guide and the notification sender on the same Android channels.
AndroidNotificationChannel chatChannel({required bool silent}) => silent
    ? const AndroidNotificationChannel(
        'quiet',
        '静默消息',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
      )
    : const AndroidNotificationChannel(
        'messages',
        '聊天消息',
        importance: Importance.high,
      );

class AndroidNotificationSettings {
  AndroidNotificationSettings({required bool silent})
    : channel = chatChannel(silent: silent);

  final AndroidNotificationChannel channel;
  static const _system = MethodChannel('tr_chat/notification_settings');

  static Future<void> updateBadge(Map<int, int> unread) =>
      _system.invokeMethod<void>('badge', unread);

  Future<Map<String, bool?>> status() async =>
      await _system.invokeMapMethod<String, bool?>('status', channel.id) ?? {};

  Future<bool> open(
    NotificationPage page, {
    required bool createChannel,
  }) async {
    if (page == NotificationPage.channel && createChannel) {
      // Allow setup before the first message, without posting a notification.
      try {
        await AndroidFlutterLocalNotificationsPlugin()
            .createNotificationChannel(channel);
      } on PlatformException {
        // The native side falls back to the app's notification settings.
      }
    }
    return await _system.invokeMethod<bool>('open', {
          'page': page.name,
          'id': channel.id,
        }) ??
        false;
  }
}
