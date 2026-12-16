import 'package:deadbug/screens/workout_screen.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:flutter_test/flutter_test.dart';

Session paused(String name, String? workoutId) => Session(
  id: name,
  name: name,
  status: 'paused',
  startedAt: DateTime.utc(2026, 12, 15),
  blocks: [],
  workoutId: workoutId,
);

void main() {
  test('a paused session of the workout counts, by version or name', () {
    final unfinished = [
      paused('PT routine', 'v2'), // this version
      paused('PT routine', 'v1'), // an earlier version, same name
      paused('Legs day', 'v9'), // another workout
      paused('Logged by hand', null),
    ];
    expect(pausedOf(unfinished, 'v2', 'PT routine'), 2);
    expect(pausedOf(unfinished, 'v3', 'Upper body'), 0);
  });
}
