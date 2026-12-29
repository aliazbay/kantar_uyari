import 'dart:io' show Platform;

import 'package:geolocator/geolocator.dart';

class LocationService {
  Future<void> openSettings() => Geolocator.openAppSettings();

  /// The permission needed to keep working on iOS after the app is swiped away.
  Future<bool> hasAlways() async =>
      await Geolocator.checkPermission() == LocationPermission.always;

  /// Asks for permission if needed; returns a message if there is still a problem, otherwise null.
  Future<String?> ensurePermission() async {
    if (await Geolocator.isLocationServiceEnabled() &&
        await Geolocator.checkPermission() == LocationPermission.denied) {
      await Geolocator.requestPermission();
    }
    return problem();
  }

  /// Checks without asking: a Turkish message for whatever blocks location, or null if all is well.
  Future<String?> problem() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return 'Telefonun konum (GPS) servisi kapalı. Açmadan kantar uyarısı gelmez.';
    }
    final p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      return 'Konum izni verilmedi. Uyarı için konum izni gerekli.';
    }
    if (p == LocationPermission.deniedForever) {
      return 'Konum izni kalıcı olarak reddedilmiş. Telefon ayarlarından izin verin.';
    }
    // Approximate location is off by several km, so the road cannot be determined.
    if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) {
      return 'Kesin konum kapalı. Telefon ayarlarında uygulamanın konum izninden '
          '"Kesin Konum"u açın; yoksa kantar uyarısı gelmez.';
    }
    return null;
  }

  Stream<Position> stream() {
    final LocationSettings settings;
    if (Platform.isAndroid) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 20,
        intervalDuration: const Duration(seconds: 3),
        // flutter_background_service manages the foreground service and its notification.
        // If "Location Accuracy" is off on the phone, Google's location service wants to show a
        // confirmation dialog; a background service has no screen, so it fails and never sends
        // a position. Android's own location manager is used directly instead.
        forceLocationManager: true,
      );
    } else if (Platform.isIOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 20,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: false,
        allowBackgroundLocationUpdates: true,
      );
    } else {
      settings = const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      );
    }
    return Geolocator.getPositionStream(locationSettings: settings);
  }
}
