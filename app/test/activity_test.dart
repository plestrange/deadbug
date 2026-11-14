import 'package:deadbug/activities/activity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('distances: two decimals under 10, one above', () {
    expect(formatDistance(995.88, 'mi'), '0.62 mi');
    expect(formatDistance(995.88, 'km'), '1.00 km');
    expect(formatDistance(21097.5, 'km'), '21.1 km');
  });

  test('times and paces', () {
    expect(formatDuration(385), '6:25');
    expect(formatDuration(3723), '1:02:03');
    expect(formatPace(385, 970.4, 'mi'), '10:38');
    expect(formatPace(385, 970.4, 'km'), '6:37');
    expect(formatPace(385, null, 'km'), '–');
  });

  test('rides give speed, runs give pace', () {
    expect(formatSpeed(3600, 25000, 'km'), '25.0');
    expect(formatSpeed(3600, 25000, 'mi'), '15.5');
    expect(formatSpeed(3600, null, 'mi'), '–');
    expect(rate('cycling', 3600, 25000, 'mi'), (value: '15.5', label: 'mph'));
    expect(rate('cycling', 3600, 25000, 'km'), (value: '25.0', label: 'km/h'));
    expect(rate('running', 385, 970.4, 'mi'), (
      value: '10:38',
      label: 'Pace /mi',
    ));
  });

  test('from the API', () {
    final a = ActivitySummary.fromJson({
      'id': 'a1',
      'sport': 'cycling',
      'started_at': '2026-11-11T17:19:41Z',
      'ended_at': '2026-11-11T18:19:41Z',
      'duration_s': 3600,
      'distance_m': 25000,
      'distance_estimated': true,
      'heart_rate_avg': 140,
      'feeling': 'great',
    });
    expect((a.name, a.running, a.distanceM), ('Ride', false, 25000.0));
  });
}
