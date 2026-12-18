import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../domain/alerts.dart';
import '../domain/downloads.dart';
import '../domain/file_size.dart';
import 'android_notification_settings.dart';

abstract interface class NotificationDevice {
  Future<bool> authorize({required bool request});
  Future<void> background(bool enable);
  Future<void> show(MessageAlert alert, {required bool silent, int unread = 1});
  Future<void> badge(Map<String, int> unread);
  Future<void> downloads(String target, DownloadSummary? summary);
  Future<void> clear();
  Future<void> dismiss(String target);
  set onOpen(void Function(String)? callback);
}

class DeviceNotifications implements NotificationDevice {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const refresh = MethodChannel('tr_chat/refresh');
  AndroidFlutterLocalNotificationsPlugin? get android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  IOSFlutterLocalNotificationsPlugin? get ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();
  @override
  void Function(String)? onOpen;
  Future<void>? _ready;
  Future<void> initialize() => _ready ??= _initialize();

  Future<void> _initialize() async {
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_chat_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      windows: WindowsInitializationSettings(
        appName: 'TR Chat',
        appUserModelId: 'TimeRunis.TRChat',
        guid: '367eb12c-97b9-4090-b221-21b73b1bbb64',
      ),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) => _open(response.payload),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) {
      _open(launch?.notificationResponse?.payload);
    }
  }

  void _open(String? target) {
    if (target == null || target.isEmpty) return;
    if (Platform.isWindows && onOpen != null) {
      const MethodChannel('tr_chat/window').invokeMethod<void>('activate');
    }
    onOpen?.call(target);
  }

  @override
  Future<bool> authorize({required bool request}) async {
    await initialize();
    if (Platform.isAndroid) {
      if (request) await android!.requestNotificationsPermission();
      return await android!.areNotificationsEnabled() == true;
    }
    if (Platform.isIOS) {
      if (request || (await ios!.checkPermissions())?.isEnabled == true) {
        // Existing installations requested alerts and sound without badges.
        await ios!.requestPermissions(alert: true, sound: true, badge: true);
      }
      return (await ios!.checkPermissions())?.isEnabled == true;
    }
    return Platform.isWindows;
  }

  @override
  Future<void> background(bool enable) async {
    if (Platform.isAndroid) {
      await initialize();
      if (!enable) {
        await android!.stopForegroundService();
        return;
      }
      await android!.startForegroundService(
        id: 1,
        title: 'TR Chat',
        body: '正在后台接收消息',
        startType: AndroidServiceStartType.startNotSticky,
        foregroundServiceTypes: const {
          AndroidServiceForegroundType.foregroundServiceTypeRemoteMessaging,
        },
        notificationDetails: const AndroidNotificationDetails(
          'connection_v2',
          '后台连接',
          importance: Importance.low,
          priority: Priority.low,
          silent: true,
          ongoing: true,
          channelShowBadge: false,
          showWhen: false,
          autoCancel: false,
          playSound: false,
          enableVibration: false,
        ),
      );
    } else if (Platform.isIOS) {
      await refresh.invokeMethod<void>('schedule', enable);
    }
  }

  // One notification per membership, with a stable ID across app restarts.
  int _id(String target) =>
      (ByteData.sublistView(
            Uint8List.fromList(sha256.convert(utf8.encode(target)).bytes),
          ).getUint32(0) &
          0x3fffffff) +
      2;

  @override
  Future<void> badge(Map<String, int> unread) async {
    if (Platform.isIOS) {
      final total = unread.values.fold<int>(0, (n, count) => n + count);
      await const MethodChannel('tr_chat/badge')
          .invokeMethod<void>('set', total);
    } else if (Platform.isAndroid) {
      await AndroidNotificationSettings.updateBadge({
        for (final entry in unread.entries) _id(entry.key): entry.value,
      });
    }
  }

  @override
  Future<void> show(
    MessageAlert alert, {
    required bool silent,
    int unread = 1,
  }) async {
    await initialize();
    final channel = chatChannel(silent: silent);
    await _plugin.show(
      id: _id(alert.target),
      title: alert.title,
      body: alert.body,
      payload: alert.target,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          category: AndroidNotificationCategory.message,
          number: unread,
          channelShowBadge: true,
          visibility: NotificationVisibility.private,
          playSound: channel.playSound,
          enableVibration: channel.enableVibration,
          silent: silent,
          importance: channel.importance,
          priority: silent ? Priority.low : Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentSound: !silent,
          presentBanner: true,
          presentList: true,
          interruptionLevel: silent
              ? InterruptionLevel.passive
              : InterruptionLevel.active,
        ),
        windows: WindowsNotificationDetails(
          audio: silent ? WindowsNotificationAudio.silent() : null,
        ),
      ),
    );
  }

  @override
  Future<void> downloads(String target, DownloadSummary? summary) async {
    if (!Platform.isAndroid) return;
    await initialize();
    // ID 1 belongs to the connection service. Message IDs start at 2.
    const id = 0;
    if (summary == null) {
      await _plugin.cancel(id: id);
      return;
    }
    if (await android!.areNotificationsEnabled() != true) return;
    final waiting = summary.waiting > 0 ? ' · ${summary.waiting} 个等待中' : '';
    await _plugin.show(
      id: id,
      title: '正在下载 ${summary.active} 个文件 · ${summary.percent}%',
      body:
          '${readableSize(summary.received)} / '
          '${readableSize(summary.total)}$waiting',
      payload: target,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'downloads',
          '下载进度',
          category: AndroidNotificationCategory.progress,
          importance: Importance.low,
          priority: Priority.low,
          visibility: NotificationVisibility.private,
          silent: true,
          onlyAlertOnce: true,
          ongoing: true,
          autoCancel: false,
          playSound: false,
          enableVibration: false,
          showWhen: false,
          channelShowBadge: false,
          timeoutAfter: 60000,
          showProgress: true,
          maxProgress: 100,
          progress: summary.percent,
        ),
      ),
    );
  }

  @override
  Future<void> dismiss(String target) => _plugin.cancel(id: _id(target));
  @override
  Future<void> clear() async {
    if (!Platform.isAndroid) return _plugin.cancelAll();
    // Changing message preferences must leave downloads and the service alone.
    for (final notification in await _plugin.getActiveNotifications()) {
      final id = notification.id;
      if (id != null && id >= 2) await _plugin.cancel(id: id);
    }
  }
}
