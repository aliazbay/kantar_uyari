import 'geo.dart';

/// Cleans up heading and speed: derives them from successive positions when GPS omits them (negative).
/// No alert can be given without a heading, so on phones that leave these values out
/// the alerts would never appear at all.
class MotionEstimator {
  /// Displacement needed for a reliable heading (larger than GPS jitter).
  static const double minBaseM = 50;

  /// If [minBaseM] was not covered within this time, the vehicle counts as stopped.
  static const Duration maxGap = Duration(seconds: 60);

  /// A vehicle that covers [minBaseM] in this time (≥ 36 km/h) cannot turn sharply, so the heading
  /// from displacement is reliable. A device heading off by more than [maxDisagreeDeg] is wrong.
  static const Duration freshGap = Duration(seconds: 5);
  static const double maxDisagreeDeg = 45;

  double? _lat, _lon;
  DateTime? _time;
  double _heading = -1;
  double _speed = 0;

  ({double headingDeg, double speedMps}) update({
    required double lat,
    required double lon,
    required double headingDeg,
    required double speedMps,
    required DateTime time,
  }) {
    var deviceWrong = false;
    final t0 = _time;
    if (t0 == null) {
      _anchor(lat, lon, time);
    } else {
      final dt = time.difference(t0);
      final d = distanceM(_lat!, _lon!, lat, lon);
      if (dt > maxGap) {
        _heading = -1;
        _speed = 0;
        _anchor(lat, lon, time);
      } else if (d >= minBaseM && dt.inMilliseconds > 0) {
        _heading = bearingDeg(_lat!, _lon!, lat, lon);
        _speed = d / (dt.inMilliseconds / 1000);
        deviceWrong = dt <= freshGap && angleDiff(headingDeg, _heading) > maxDisagreeDeg;
        _anchor(lat, lon, time);
      }
    }
    return (
      headingDeg: headingDeg >= 0 && !deviceWrong ? headingDeg : _heading,
      speedMps: speedMps >= 0 ? speedMps : _speed,
    );
  }

  void _anchor(double lat, double lon, DateTime t) {
    _lat = lat;
    _lon = lon;
    _time = t;
  }
}
