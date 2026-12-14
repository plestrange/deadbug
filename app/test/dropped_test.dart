import 'package:deadbug/sessions/dropped.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_test.dart' show exercise, session, set;

void main() {
  final started = DateTime.utc(2026, 12, 12, 7);

  /// The same session as [s], as another device would have it.
  Session copy(Session s) => Session.fromJson(s.toJson());

  test('sets logged here, or changed here, that the other copy lacks', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Goblet squat', sets: [set(1, reps: 10), set(2, reps: 10)]),
        exercise(
          'Clamshell',
          sides: 'each_side',
          sets: [set(1, side: 'left')],
        ),
      ],
    );
    final theirs = copy(mine);
    // Here: round 2 changed to 8 reps, and a round 3 logged.
    final squat = mine.blocks.first.exercises.first;
    squat.sets[1].reps = 8;
    squat.sets.add(
      set(3, reps: 12)
        ..weight = 25
        ..weightUnit = 'lb',
    );

    final dropped = Dropped.between(mine, theirs);
    expect(dropped.sets, [
      'Goblet squat, round 2: 8 reps',
      'Goblet squat, round 3: 12 reps, 25 lb',
    ]);
    expect(
      dropped.message,
      'Another device saved PT routine first, so 2 sets from this phone '
      'weren\'t kept. They\'re listed in the Error log.',
    );
    expect(
      dropped.logLine,
      'Not kept, another device saved first: PT routine, started '
      '2026-12-12T07:00:00.000Z (session s1). Sets: Goblet squat, round 2: '
      '8 reps; Goblet squat, round 3: 12 reps, 25 lb',
    );
  });

  test('deleted there: every set here was dropped', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise(
          'Clamshell',
          sides: 'each_side',
          sets: [set(1, side: 'left', durationS: 30)],
        ),
      ],
    );
    final dropped = Dropped.between(mine, null);
    expect(dropped.sets, ['Clamshell, round 1, left: 30 s']);
    expect(dropped.message, contains('1 set from this phone wasn\'t kept.'));
  });

  test('no sets lost, other changes were', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Goblet squat', sets: [set(1, reps: 10)]),
      ],
    );
    final theirs = copy(mine);
    mine.notes = 'Felt strong';
    final dropped = Dropped.between(mine, theirs);
    expect(dropped.sets, isEmpty);
    expect(
      dropped.message,
      'Another device saved PT routine first, so the changes made on this '
      'phone weren\'t kept.',
    );
    expect(dropped.logLine, endsWith('No sets were lost; other changes were.'));
  });
}
