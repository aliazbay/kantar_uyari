import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../models/station.dart';
import 'alert_engine.dart';
import 'location_service.dart';
import 'motion.dart';
import 'notification_service.dart';
import 'settings.dart';
import 'speech_service.dart';
import 'station_repository.dart';

/// Listens to the location, feeds [AlertEngine], and turns alerts into notifications (+ optional speech).
/// Not tied to the screen: it runs inside the background service on Android and the headless
/// tracking engine on iOS, and keeps going when the screen is closed.
class Tracker {
  Tracker({this.onStatus});

  /// Called when the next station changes (to show it if the screen is open).
  final void Function(Station? next, double? distM)? onStatus;

  final _loc = LocationService();
  final _notif = NotificationService();
  final _speech = SpeechService();
  final _settings = Settings();
  final _motion = MotionEstimator();

  StreamSubscription<Position>? _sub;
  Timer? _retry;
  AlertEngine? _engine;
  bool _stopped = false;

  /// Returns an error message (no location permission/GPS), or null on success.
  Future<String?> start() async {
    await _notif.init();
    await _speech.init();
    final stations = await StationRepository().loadAll();
    final err = await _loc.ensurePermission();
    if (err != null) return err;
    _engine = AlertEngine(stations);
    if (!_stopped) _listen();
    return null;
  }

  void _listen() {
    _sub = _loc.stream().listen(
      _handle,
      // The stream can stay dead after GPS is switched off and on; listen again after a while.
      onError: (Object _) => _listenAgain(),
      onDone: _listenAgain,
    );
  }

  void _listenAgain() {
    if (_stopped || (_retry?.isActive ?? false)) return;
    _retry = Timer(const Duration(seconds: 10), () async {
      await _sub?.cancel();
      if (!_stopped) _listen();
    });
  }

  Future<void> stop() async {
    _stopped = true;
    _retry?.cancel();
    await _sub?.cancel();
    _sub = null;
    await _speech.stop();
  }

  Future<void> _handle(Position p) async {
    final engine = _engine;
    if (engine == null) return;
    // geolocator reports a speed or heading the device lacks or could not verify as 0.0, so 0
    // does not mean "stopped". In that case the actual displacement is used.
    final noHeading = p.heading.isNaN || p.heading <= 0;
    final noSpeed = p.speed.isNaN || p.speed <= 0;
    final m = _motion.update(
      lat: p.latitude,
      lon: p.longitude,
      headingDeg: noHeading ? -1 : p.heading,
      speedMps: noSpeed ? -1 : p.speed,
      time: p.timestamp,
    );
    final events = engine.update(
      lat: p.latitude,
      lon: p.longitude,
      headingDeg: m.headingDeg,
      speedMps: m.speedMps,
    );
    onStatus?.call(engine.nearestAhead, engine.nearestAheadDistM);
    if (events.isEmpty) return;
    final e = events.last; // the nearest one
    await _notif.showAlert(e);
    if (await _settings.voiceEnabled()) {
      // The horn first, then the voice readout.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await _speech.speak(e.speechTr);
    }
  }
}
