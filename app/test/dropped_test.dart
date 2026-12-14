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
    final synced = Dropped.fingerprints(mine);
    // Here: round 2 changed to 8 reps, and a round 3 logged.
    final squat = mine.blocks.first.exercises.first;
    squat.sets[1].reps = 8;
    squat.sets.add(
      set(3, reps: 12)
        ..weight = 25
        ..weightUnit = 'lb',
    );

    final dropped = Dropped.between(mine, theirs, synced: synced);
    expect(dropped.sets, [
      'Goblet squat, round 2: 8 reps',
      'Goblet squat, round 3: 12 reps, 25 lb',
    ]);
    expect(
      dropped.message,
      'Another device saved PT routine first, so 2 sets from this phone '
      'weren\'t kept. Details are in the Error log.',
    );
    expect(
      dropped.logLine,
      'Not kept, another device saved first: PT routine, started '
      '2026-12-12T07:00:00.000Z (session s1). Not kept: Goblet squat, '
      'round 2: 8 reps; Goblet squat, round 3: 12 reps, 25 lb',
    );
  });

  test('what the other device logged or changed isn\'t this phone\'s', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Goblet squat', sets: [set(1, reps: 10)]),
      ],
    );
    final synced = Dropped.fingerprints(mine);
    final theirs = copy(mine);
    final there = theirs.blocks.first.exercises.first.sets;
    there.first.reps = 12; // changed there
    there.add(set(2, reps: 10)); // logged there
    mine.blocks.first.exercises.first.sets.add(set(2, reps: 8)); // logged here

    final dropped = Dropped.between(mine, theirs, synced: synced);
    expect(dropped.sets, ['Goblet squat, round 2: 8 reps']);
    expect(dropped.back, isEmpty);
  });

  test('not knowing what was synced: what the other copy lacks, none back', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Goblet squat', sets: [set(1, reps: 10), set(2, reps: 10)]),
      ],
    );
    final theirs = copy(mine);
    mine.blocks.first.exercises.first.sets
      ..removeLast()
      ..add(set(3, reps: 8));
    final dropped = Dropped.between(mine, theirs);
    expect(dropped.sets, ['Goblet squat, round 3: 8 reps']);
    expect(dropped.back, isEmpty);
  });

  test('a resistance the server filled in isn\'t a change', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Push-up', sets: [set(1, reps: 10)]),
      ],
    );
    final theirs = copy(mine);
    // Sent with none; the server sends back the exercise's.
    theirs.blocks.first.exercises.first.sets.first.resistance =
        'loaded_bodyweight';
    expect(Dropped.between(mine, theirs).sets, isEmpty);
  });

  test('a set deleted here that the other copy has is back', () {
    final mine = session(
      's1',
      started,
      exercises: [
        exercise('Goblet squat', sets: [set(1, reps: 10), set(2, reps: 10)]),
      ],
    );
    final theirs = copy(mine);
    final synced = Dropped.fingerprints(mine);
    mine.blocks.first.exercises.first.sets.removeLast(); // mis-logged
    mine.blocks.first.exercises.first.sets.first.reps = 9;
    final dropped = Dropped.between(mine, theirs, synced: synced);
    expect(dropped.sets, ['Goblet squat, round 1: 9 reps']);
    expect(dropped.back, ['Goblet squat, round 2: 10 reps']);
    expect(
      dropped.message,
      'Another device saved PT routine first, so 1 set from this phone '
      'wasn\'t kept and 1 set deleted on this phone is back. Details are in '
      'the Error log.',
    );
    expect(
      dropped.logLine,
      endsWith(
        'Not kept: Goblet squat, round 1: 9 reps. Deleted here, back: '
        'Goblet squat, round 2: 10 reps',
      ),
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
