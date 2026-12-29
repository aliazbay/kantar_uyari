import 'dart:math' as math;

import '../models/station.dart';
import 'geo.dart';

/// Distance text for speech, e.g. "10 kilometre", "500 metre".
String formatDistanceTr(double m) {
  if (m >= 1500) return '${(m / 1000).round()} kilometre';
  if (m >= 750) return '1 kilometre';
  final r = (m / 100).round() * 100;
  final v = r < 100 ? 100 : r;
  return '$v metre';
}

/// Short distance text: "10 km", "800 m".
String formatDistanceShort(double m) {
  if (m >= 1500) return '${(m / 1000).round()} km';
  if (m >= 950) return '1 km';
  return '${((m / 100).round() * 100).clamp(100, 900)} m';
}

class AlertEvent {
  final Station station;
  final int thresholdM;

  /// Distance along the road if road data exists, otherwise straight-line distance.
  final double distanceM;

  const AlertEvent(this.station, this.thresholdM, this.distanceM);

  String get titleTr => 'Kantar ${formatDistanceShort(distanceM)} ileride';

  String get bodyTr {
    final road = station.roadKey;
    return [
      station.name,
      if (road != null) road,
      if (!station.verified) 'doğrulanmamış',
    ].join(' · ');
  }

  String get speechTr {
    final d = formatDistanceTr(distanceM);
    if (thresholdM <= 1000) {
      return 'Dikkat! $d sonra denetim istasyonu. Kantara girmeyi unutmayın.';
    }
    return 'Dikkat! $d sonra denetim istasyonu var.';
  }
}

/// Takes location updates and produces alerts for the stations ahead.
/// Platform-independent (works on plain numbers only), which makes it testable.
class AlertEngine {
  /// Alert thresholds (metres), smallest first.
  static const List<int> thresholds = [1000, 10000];

  /// The state of stations farther away than this is reset.
  static const double resetRadiusM = 15000;

  /// Minimum speed that counts as moving (m/s), about 14 km/h.
  static const double minSpeedMps = 4.0;

  /// A station without road data is "ahead" if it is at most this many degrees off the heading.
  static const double aheadAngleDeg = 70;

  /// A driver this close to an approach path counts as being on it (GPS error + road width).
  static const double onRoadM = 50;

  /// Largest allowed difference between the heading and the direction of the road.
  static const double roadAngleDeg = 60;

  List<Station> stations;

  final Map<String, int> _lastFired = {};
  final Map<String, double> _lastDist = {};
  final Set<String> _passed = {};

  Station? nearestAhead;
  double? nearestAheadDistM;

  AlertEngine(this.stations);

  void reset() {
    _lastFired.clear();
    _lastDist.clear();
    _passed.clear();
    nearestAhead = null;
    nearestAheadDistM = null;
  }

  /// Pass a negative [headingDeg] if it is unknown. Returns the alerts to announce now.
  List<AlertEvent> update({
    required double lat,
    required double lon,
    required double headingDeg,
    required double speedMps,
  }) {
    final moving = speedMps >= minSpeedMps && headingDeg >= 0;
    final events = <AlertEvent>[];
    Station? best;
    double bestD = double.infinity;

    for (final s in stations) {
      final d = distanceM(lat, lon, s.lat, s.lon);

      if (d > resetRadiusM) {
        _lastFired.remove(s.id);
        _lastDist.remove(s.id);
        _passed.remove(s.id);
        continue;
      }
      if (_passed.contains(s.id)) continue;

      final prev = _lastDist[s.id];
      _lastDist[s.id] = d;
      final movingAway = d < 1000 && prev != null && d > prev + 15;

      double dist;
      if (s.hasRoad) {
        final r = roadRemaining(s, lat, lon, moving ? headingDeg : -1);
        if (r == null) {
          // Not on an approach path. Moving away while close by means the station was passed.
          if (movingAway) _passed.add(s.id);
          continue;
        }
        dist = r;
      } else {
        if (movingAway) {
          _passed.add(s.id);
          continue;
        }
        var ahead = true;
        if (moving && d >= 400) {
          final b = bearingDeg(lat, lon, s.lat, s.lon);
          ahead = angleDiff(b, headingDeg) <= aheadAngleDeg;
        }
        if (!ahead) {
          // A station that was already announced is now behind: passed.
          if (_lastFired.containsKey(s.id) && d < 3000) _passed.add(s.id);
          continue;
        }
        dist = d;
      }

      if (dist < bestD) {
        bestD = dist;
        best = s;
      }

      if (!moving) continue; // No new alerts while standing still.

      int? hit;
      for (final t in thresholds) {
        if (dist <= t) {
          hit = t;
          break;
        }
      }
      if (hit != null) {
        final last = _lastFired[s.id];
        if (last == null || hit < last) {
          _lastFired[s.id] = hit;
          events.add(AlertEvent(s, hit, dist));
        }
      }
    }

    nearestAhead = best;
    nearestAheadDistM = best == null ? null : bestD;

    // If there are several at once, put the nearest last (that one stays on screen).
    events.sort((a, b) => b.distanceM.compareTo(a.distanceM));
    return events;
  }

  /// If the driver is on one of the approach paths and moving along it, the remaining road
  /// distance to the station; otherwise null. The heading is ignored if [headingDeg] < 0.
  static double? roadRemaining(Station s, double lat, double lon, double headingDeg) {
    const pad = 0.001; // about 100 m
    final kx = 111320.0 * math.cos(lat * math.pi / 180);
    const ky = 110540.0;
    double? bestRem;
    var bestOff = double.infinity;

    for (final p in s.paths) {
      if (lat < p.minLat - pad || lat > p.maxLat + pad) continue;
      if (lon < p.minLon - pad || lon > p.maxLon + pad) continue;
      for (var i = 0; i < p.lat.length - 1; i++) {
        // Planar coordinates centred on the user (metres).
        final ax = (p.lon[i] - lon) * kx, ay = (p.lat[i] - lat) * ky;
        final bx = (p.lon[i + 1] - lon) * kx, by = (p.lat[i + 1] - lat) * ky;
        final dx = bx - ax, dy = by - ay;
        final l2 = dx * dx + dy * dy;
        final t = l2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / l2).clamp(0.0, 1.0);
        final qx = ax + t * dx, qy = ay + t * dy;
        final off = math.sqrt(qx * qx + qy * qy);
        if (off > onRoadM || off >= bestOff) continue;
        if (headingDeg >= 0) {
          final segBearing = (math.atan2(dx, dy) * 180 / math.pi + 360) % 360;
          if (angleDiff(segBearing, headingDeg) > roadAngleDeg) continue;
        }
        bestOff = off;
        bestRem = p.remaining[i + 1] + math.sqrt(l2) * (1 - t);
      }
    }
    return bestRem;
  }
}
