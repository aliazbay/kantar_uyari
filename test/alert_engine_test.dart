import 'package:flutter_test/flutter_test.dart';
import 'package:kantar_uyari/models/station.dart';
import 'package:kantar_uyari/services/alert_engine.dart';

const _mPerDeg = 111320.0;
const _stationM = 11200.0;

double _lat(double m) => 40.0 + m / _mPerDeg;

/// The driver goes from south to north along longitude 30.0 (metres `fromM` → `toM`).
List<AlertEvent> drive(AlertEngine e, double fromM, double toM,
    {double lon = 30.0, double heading = 0, double step = 50}) {
  final all = <AlertEvent>[];
  for (double m = fromM; m <= toM; m += step) {
    all.addAll(e.update(lat: _lat(m), lon: lon, headingDeg: heading, speedMps: 22));
  }
  return all;
}

void main() {
  group('station without road data (heading estimate)', () {
    // The station is in the north; the driver goes from south to north.
    const station = Station(id: 's1', name: 'Test', lat: 40.0 + _stationM / _mPerDeg, lon: 30.0);

    test('the 10 km and 1 km alerts each fire once', () {
      final e = AlertEngine([station]);
      final ev = drive(e, 0, _stationM + 100);
      expect(ev.map((x) => x.thresholdM).toList(), [10000, 1000]);
    });

    test('no alert again after the station is passed', () {
      final e = AlertEngine([station]);
      drive(e, 0, _stationM + 100);
      expect(drive(e, _stationM + 100, 14000), isEmpty);
    });

    test('no alert for a station behind the driver', () {
      final e = AlertEngine([station]);
      final ev = e.update(lat: _lat(_stationM + 5000), lon: 30.0, headingDeg: 0, speedMps: 22);
      expect(ev, isEmpty);
    });

    test('drivers going the other way are not alerted', () {
      final e = AlertEngine([station]);
      expect(e.update(lat: 40.0, lon: 30.0, headingDeg: 180, speedMps: 22), isEmpty);
    });

    test('no alert while standing still', () {
      final e = AlertEngine([station]);
      expect(e.update(lat: _lat(10000), lon: 30.0, headingDeg: 0, speedMps: 0), isEmpty);
    });

    test('opened 3 km before: alerts at the current distance first, then at 1 km', () {
      final e = AlertEngine([station]);
      final ev = drive(e, _stationM - 3000, _stationM + 100);
      expect(ev.map((x) => x.thresholdM).toList(), [10000, 1000]);
      expect(ev.first.distanceM, closeTo(3000, 60));
    });
  });

  group('station with an approach path', () {
    // One-way road running from south to north to the station (13 km), station at its end.
    final path = RoadPath.fromPoints([
      for (double m = _stationM - 13000; m <= _stationM; m += 1000) [_lat(m), 30.0],
      [_lat(_stationM), 30.0],
    ]);
    final station = Station(
      id: 'r1',
      name: 'Yol kantarı',
      lat: _lat(_stationM),
      lon: 30.0,
      roadKey: 'D 100',
      paths: [path],
    );

    test('10 km and 1 km alerts fire on the road when heading to the station', () {
      final e = AlertEngine([station]);
      final ev = drive(e, 0, _stationM + 100);
      expect(ev.map((x) => x.thresholdM).toList(), [10000, 1000]);
      expect(ev.first.distanceM, closeTo(10000, 60));
      expect(ev.first.bodyTr, contains('D 100'));
    });

    test('a driver on a parallel road is not alerted', () {
      final e = AlertEngine([station]);
      // A road 500 m to the east.
      expect(drive(e, 0, _stationM + 100, lon: 30.0 + 500 / (_mPerDeg * 0.766)), isEmpty);
    });

    test('a driver going the other way on the same road is not alerted', () {
      final e = AlertEngine([station]);
      final all = <AlertEvent>[];
      for (double m = _stationM - 500; m >= 0; m -= 50) {
        all.addAll(e.update(lat: _lat(m), lon: 30.0, headingDeg: 180, speedMps: 22));
      }
      expect(all, isEmpty);
    });

    test('a driver crossing the road at a right angle is not alerted', () {
      final e = AlertEngine([station]);
      expect(e.update(lat: _lat(5000), lon: 30.0, headingDeg: 90, speedMps: 22), isEmpty);
    });

    test('no alert again after the station is passed', () {
      final e = AlertEngine([station]);
      drive(e, 0, _stationM);
      expect(drive(e, _stationM, 14000), isEmpty);
    });

    test('a driver joining the road late gets the 10 km alert right away', () {
      final e = AlertEngine([station]);
      // First drives off the road (2 km to the east), then joins it with 6 km to go.
      expect(drive(e, 0, _stationM - 6000, lon: 30.03), isEmpty);
      final ev = drive(e, _stationM - 6000, _stationM + 100);
      expect(ev.map((x) => x.thresholdM).toList(), [10000, 1000]);
      expect(ev.first.distanceM, closeTo(6000, 60));
    });
  });

  test('distance text', () {
    expect(formatDistanceTr(9990), '10 kilometre');
    expect(formatDistanceTr(1000), '1 kilometre');
    expect(formatDistanceTr(480), '500 metre');
    expect(formatDistanceShort(9990), '10 km');
    expect(formatDistanceShort(980), '1 km');
    expect(formatDistanceShort(640), '600 m');
  });
}
