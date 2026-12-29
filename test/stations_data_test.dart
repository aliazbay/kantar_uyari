import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kantar_uyari/models/station.dart';
import 'package:kantar_uyari/services/alert_engine.dart';
import 'package:kantar_uyari/services/geo.dart';

/// Uses the real bundled data: drives every approach path of every station from start to end.
void main() {
  final raw = jsonDecode(File('assets/stations.json').readAsStringSync()) as Map<String, dynamic>;
  final stations = [
    for (final j in raw['stations'] as List) Station.fromJson(j as Map<String, dynamic>)
  ];

  test('the list is not empty, every record has a road and ids are unique', () {
    expect(stations.where((s) => s.verified), isNotEmpty);
    expect(stations.where((s) => !s.hasRoad), isEmpty);
    expect(stations.map((s) => s.id).toSet().length, stations.length);
  });

  test('no streets, bus stops or shops that are not weigh stations', () {
    final junk = RegExp(
        r'sokak|sokağı|cadde|apartman|durağı|eczane|cami|market|veteriner|dere|köyü|mahalle|trafik',
        caseSensitive: false);
    expect(stations.map((s) => s.name).where(junk.hasMatch), isEmpty);
  });

  /// Drives the approach path from start to end at 80 km/h and returns every alert.
  List<AlertEvent> drive(RoadPath p) {
    final events = <AlertEvent>[];
    final engine = AlertEngine(stations);
    for (var i = 0; i < p.lat.length - 1; i++) {
      final seg = distanceM(p.lat[i], p.lon[i], p.lat[i + 1], p.lon[i + 1]);
      final h = bearingDeg(p.lat[i], p.lon[i], p.lat[i + 1], p.lon[i + 1]);
      final n = (seg / 66).ceil().clamp(1, 100000); // one position every 3 seconds
      for (var k = 0; k < n; k++) {
        final t = k / n;
        events.addAll(engine.update(
          lat: p.lat[i] + t * (p.lat[i + 1] - p.lat[i]),
          lon: p.lon[i] + t * (p.lon[i + 1] - p.lon[i]),
          headingDeg: h,
          speedMps: 22,
        ));
      }
    }
    return events;
  }

  test('10 km and 1 km alerts fire on every approach path', () {
    final missed = <String>[];
    for (final s in stations) {
      for (final p in s.paths) {
        final len = p.remaining.first;
        final fired = {
          for (final e in drive(p))
            if (e.station.id == s.id) e.thresholdM: e.distanceM
        };
        final far = fired[10000], near = fired[1000];
        final farOk = far != null && (far - (len < 10000 ? len : 10000)).abs() < 300;
        final nearOk = near != null && near > 700;
        if (!farOk || !nearOk) missed.add('${s.id} ${s.name} yol=${len.round()} m $fired');
      }
    }
    expect(missed, isEmpty);
  });

  test('a station on the opposite carriageway does not alert', () {
    // Except Şanlıurfa: there both directions really share the same road at the interchange.
    final wrong = <String>[];
    for (final s in stations.where((s) => !s.name.startsWith('Şanlıurfa'))) {
      for (final p in s.paths) {
        for (final e in drive(p)) {
          if (e.station.id != s.id && distanceM(s.lat, s.lon, e.station.lat, e.station.lon) < 2000) {
            wrong.add('${s.id} ${s.name} -> ${e.station.id} ${e.distanceM.round()} m');
          }
        }
      }
    }
    expect(wrong, isEmpty);
  });

  test('an approach path never makes a U-turn back past the station', () {
    final wrong = <String>[];
    for (final s in stations) {
      for (final p in s.paths) {
        for (var i = 0; i < p.lat.length - 1; i++) {
          final seg = distanceM(p.lat[i], p.lon[i], p.lat[i + 1], p.lon[i + 1]);
          final n = (seg / 25).ceil().clamp(1, 100000);
          for (var k = 0; k < n; k++) {
            final t = k / n;
            if (p.remaining[i + 1] + seg * (1 - t) < 600) continue;
            final d = distanceM(p.lat[i] + t * (p.lat[i + 1] - p.lat[i]),
                p.lon[i] + t * (p.lon[i + 1] - p.lon[i]), s.lat, s.lon);
            if (d < 150) wrong.add('${s.id} ${s.name}');
          }
        }
      }
    }
    expect(wrong.toSet(), isEmpty);
  });
}
