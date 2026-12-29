import 'package:flutter_test/flutter_test.dart';
import 'package:kantar_uyari/services/motion.dart';

void main() {
  final t0 = DateTime(2026);
  ({double headingDeg, double speedMps}) step(MotionEstimator m, double lat, double lon, int sec,
          {double h = -1, double v = -1}) =>
      m.update(
          lat: lat, lon: lon, headingDeg: h, speedMps: v, time: t0.add(Duration(seconds: sec)));

  test('GPS heading and speed are used when available', () {
    final r = step(MotionEstimator(), 39, 32, 0, h: 123, v: 20);
    expect(r.headingDeg, 123);
    expect(r.speedMps, 20);
  });

  test('without them, both are derived from successive positions', () {
    final m = MotionEstimator();
    expect(step(m, 39, 32, 0).headingDeg, -1);
    final r = step(m, 39.001, 32, 5); // ~111 m north in 5 seconds
    expect(r.headingDeg, closeTo(0, 1));
    expect(r.speedMps, closeTo(22.2, 0.5));
  });

  test('GPS jitter of a stopped vehicle does not count as movement', () {
    final m = MotionEstimator();
    for (var i = 0; i < 40; i++) {
      final r = step(m, 39 + (i.isEven ? 0.0002 : 0), 32, i * 5); // ~22 m of jitter
      expect(r.headingDeg, -1);
      expect(r.speedMps, 0);
    }
  });

  test('when the device heading contradicts the real movement, the movement wins', () {
    final m = MotionEstimator();
    step(m, 39, 32, 0, h: 20, v: 22);
    final r = step(m, 39, 32.00077, 3, h: 20, v: 22); // ~66 m east in 3 seconds
    expect(r.headingDeg, closeTo(90, 1));
  });

  test('the device heading is kept for small differences and slow turns', () {
    final m = MotionEstimator();
    step(m, 39, 32, 0, h: 70, v: 22);
    expect(step(m, 39, 32.00077, 3, h: 70, v: 22).headingDeg, 70);
    final yavas = MotionEstimator();
    step(yavas, 39, 32, 0, h: 90, v: 6);
    expect(step(yavas, 39, 32.0007, 10, h: 180, v: 6).headingDeg, 180);
  });
}
