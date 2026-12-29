import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'alert_engine.dart';

/// Posts weigh station alerts to the notification area with a horn sound.
class NotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();

  /// On Android the sound belongs to the channel and cannot be changed once the channel exists.
  /// If you change the sound, bump the version in the channel id.
  static const _channel = AndroidNotificationChannel(
    'kantar_korna_v1',
    'Kantar uyarıları',
    description: 'Denetim istasyonuna yaklaşınca korna sesiyle uyarır',
    importance: Importance.max,
    sound: RawResourceAndroidNotificationSound('kantar_korna'),
    audioAttributesUsage: AudioAttributesUsage.notificationEvent,
  );

  /// The service's ongoing notification: silent and low importance (Android requires one).
  static const trackingChannelId = 'kantar_takip_v1';
  static const _trackingChannel = AndroidNotificationChannel(
    trackingChannelId,
    'Arka plan takibi',
    description: 'Kantarlar takip edilirken görünen sessiz bildirim',
    importance: Importance.low,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );

  Future<void> init() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        // Android tints this icon to a single colour; the full-colour app icon would look like a blob.
        android: AndroidInitializationSettings('ic_stat_kantar'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    await _android?.createNotificationChannel(_channel);
    await _android?.createNotificationChannel(_trackingChannel);
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => Platform.isAndroid
      ? _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      : null;

  /// Asks for the notification permission (Android 13+, iOS). True if granted.
  Future<bool> requestPermission() async {
    if (Platform.isAndroid) {
      return await _android?.requestNotificationsPermission() ?? true;
    }
    final ios =
        _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(alert: true, sound: true) ?? true;
  }

  Future<bool> isAllowed() async {
    if (Platform.isAndroid) return await _android?.areNotificationsEnabled() ?? true;
    final ios =
        _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return (await ios?.checkPermissions())?.isEnabled ?? true;
  }

  Future<void> showAlert(AlertEvent e) => _show(
        e.station.id.hashCode & 0x7fffffff,
        e.titleTr,
        e.bodyTr,
      );

  Future<void> showTest() => _show(1, 'Kantar 10 km ileride', 'Deneme bildirimi');

  Future<void> _show(int id, String title, String body) => _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.max,
            priority: Priority.high,
            sound: _channel.sound,
            category: AndroidNotificationCategory.navigation,
            timeoutAfter: 5 * 60 * 1000,
            ticker: title,
          ),
          iOS: const DarwinNotificationDetails(
            presentBanner: true,
            presentList: true,
            presentSound: true,
            sound: 'kantar_korna.wav', // added to the Xcode project by tool/patch_platforms.py
            interruptionLevel: InterruptionLevel.timeSensitive,
          ),
        ),
      );
}
