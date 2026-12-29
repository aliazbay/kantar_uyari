import 'dart:math' as math;

import '../services/geo.dart';

/// One road leading to a station: points ordered from far away toward the station.
/// A driver on this line, moving along it, is approaching the station.
class RoadPath {
  final List<double> lat;
  final List<double> lon;

  /// Remaining road distance to the station from each point (metres).
  final List<double> remaining;

  final double minLat, maxLat, minLon, maxLon;

  RoadPath._(this.lat, this.lon, this.remaining, this.minLat, this.maxLat, this.minLon,
      this.maxLon);

  factory RoadPath.fromPoints(List<List<double>> pts) {
    final lat = [for (final p in pts) p[0]];
    final lon = [for (final p in pts) p[1]];
    final rem = List<double>.filled(pts.length, 0);
    for (var i = pts.length - 2; i >= 0; i--) {
      rem[i] = rem[i + 1] + distanceM(lat[i], lon[i], lat[i + 1], lon[i + 1]);
    }
    return RoadPath._(lat, lon, rem, lat.reduce(math.min), lat.reduce(math.max),
        lon.reduce(math.min), lon.reduce(math.max));
  }
}

class Station {
  final String id;
  final String name;
  final double lat;
  final double lon;

  /// Do its name/tags show an official inspection station? If not, it is an unnamed roadside
  /// weighbridge from the map, which may also be a private scale.
  final bool verified;

  /// The road the station is on (e.g. "D 100"); null if unknown.
  final String? roadKey;

  /// Approach paths. If empty, only straight-line distance and a heading estimate are used.
  final List<RoadPath> paths;

  const Station({
    required this.id,
    required this.name,
    required this.lat,
    required this.lon,
    this.verified = true,
    this.roadKey,
    this.paths = const [],
  });

  bool get hasRoad => paths.isNotEmpty;

  factory Station.fromJson(Map<String, dynamic> j) {
    final road = j['road'] as Map<String, dynamic>?;
    final paths = <RoadPath>[];
    for (final p in (road?['paths'] as List? ?? const [])) {
      final pts = [
        for (final q in p as List)
          [((q as List)[0] as num).toDouble(), (q[1] as num).toDouble()]
      ];
      if (pts.length >= 2) paths.add(RoadPath.fromPoints(pts));
    }
    return Station(
      id: j['id'].toString(),
      name: (j['name'] ?? 'Denetim istasyonu').toString(),
      lat: (j['lat'] as num).toDouble(),
      lon: (j['lon'] as num).toDouble(),
      verified: j['kind'] != 'kantar',
      roadKey: road?['key']?.toString(),
      paths: paths,
    );
  }
}
