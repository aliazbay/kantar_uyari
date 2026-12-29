import 'dart:math' as math;

const double _earthR = 6371000.0;

double _rad(double d) => d * math.pi / 180.0;

/// Straight-line distance between two points (metres).
double distanceM(double lat1, double lon1, double lat2, double lon2) {
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final s1 = math.sin(dLat / 2);
  final s2 = math.sin(dLon / 2);
  final a = s1 * s1 + math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * s2 * s2;
  return 2 * _earthR * math.asin(math.min(1.0, math.sqrt(a)));
}

/// Bearing from the first point to the second (degrees, 0 = north).
double bearingDeg(double lat1, double lon1, double lat2, double lon2) {
  final p1 = _rad(lat1);
  final p2 = _rad(lat2);
  final dl = _rad(lon2 - lon1);
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) -
      math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
}

/// Smallest angle between two directions (0..180).
double angleDiff(double a, double b) {
  final d = ((a - b) % 360.0 + 540.0) % 360.0 - 180.0;
  return d.abs();
}
