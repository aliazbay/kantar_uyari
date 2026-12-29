import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

import '../models/station.dart';
import 'notification_service.dart';
import 'tracker.dart';

typedef TrackStatus = ({String name, double distM});

/// Runs tracking independently of the screen, which only starts it, stops it and shows its status.
///  - Android: a foreground service (separate Dart isolate).
///  - iOS: a second, headless Flutter engine in tool/ios/AppDelegate.swift; if the app is
///    swiped away, iOS relaunches it in the background once the vehicle moves.
class BackgroundTracking {
  final _service = FlutterBackgroundService();
  static const _ios = MethodChannel('kantar/ekran');
  final _iosStatus = StreamController<TrackStatus?>.broadcast();

  static const _evStatus = 'durum';
  static const _evStop = 'dur';
  static const _evPromote = 'onplan';

  Future<void> configure() async {
    if (!Platform.isAndroid) {
      _ios.setMethodCallHandler((c) async {
        if (c.method == _evStatus) _iosStatus.add(_parse(c.arguments as Map?));
      });
      return;
    }
    await NotificationService().init(); // the tracking channel must exist before the service starts
    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: androidTakipMain,
        autoStart: false,
        autoStartOnBoot: false,
        isForegroundMode: true,
        notificationChannelId: NotificationService.trackingChannelId,
        initialNotificationTitle: 'Kantar Uyarı',
        initialNotificationContent: 'Kantarlar takip ediliyor',
        foregroundServiceNotificationId: 4711,
        foregroundServiceTypes: [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(autoStart: false),
    );
  }

  /// Starts tracking; if it is already running, makes sure it stays healthy. Safe to call repeatedly.
  ///
  /// Permissions must already be granted and the app must be IN THE FOREGROUND: Android gives no
  /// location to a service started from the background; it looks alive but never gets a position.
  /// That is why a running service is also promoted to the foreground again every time.
  Future<void> start() async {
    if (!Platform.isAndroid) return _ios.invokeMethod('basla');
    await _service.startService();
    _service.invoke(_evPromote);
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return _ios.invokeMethod('dur');
    _service.invoke(_evStop);
    // If restarted before the shutdown finishes, the service would swallow the new request and stop.
    for (var i = 0; i < 20 && await _service.isRunning(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// iOS: asks for the "Always" location permission (needed to keep working after the app is closed).
  Future<void> requestAlways() async {
    if (Platform.isIOS) await _ios.invokeMethod('herZamanIste');
  }

  /// The "next station" text; null if there is no station nearby.
  Stream<TrackStatus?> status() =>
      Platform.isAndroid ? _service.on(_evStatus).map(_parse) : _iosStatus.stream;

  static TrackStatus? _parse(Map<dynamic, dynamic>? m) {
    final name = m?['ad'] as String?;
    final d = (m?['mesafe'] as num?)?.toDouble();
    return name == null || d == null ? null : (name: name, distM: d);
  }
}

Map<String, dynamic> _statusMap(Station? next, double? d) =>
    next == null || d == null ? {} : {'ad': next.name, 'mesafe': d};

/// Entry point of the Android foreground service.
@pragma('vm:entry-point')
Future<void> androidTakipMain(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  final tracker = Tracker(
    onStatus: (n, d) => service.invoke(BackgroundTracking._evStatus, _statusMap(n, d)),
  );
  service.on(BackgroundTracking._evStop).listen((_) async {
    await tracker.stop();
    await service.stopSelf();
  });
  service.on(BackgroundTracking._evPromote).listen((_) async {
    if (service is AndroidServiceInstance) await service.setAsForegroundService();
  });
  final err = await tracker.start();
  if (err != null) await service.stopSelf();
}

/// Entry point of the iOS tracking engine (AppDelegate.swift calls it by name).
@pragma('vm:entry-point')
Future<void> iosTakipMain() async {
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('kantar/takip');
  final tracker = Tracker(
    onStatus: (n, d) => ch.invokeMethod<void>(BackgroundTracking._evStatus, _statusMap(n, d)),
  );
  ch.setMethodCallHandler((c) async {
    if (c.method == BackgroundTracking._evStop) await tracker.stop();
  });
  await tracker.start();
}
