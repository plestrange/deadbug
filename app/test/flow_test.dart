import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> exercise(
  String name, {
  String sides = 'both_together',
  bool reps = true,
  bool duration = false,
  bool weight = false,
  int? targetReps,
  int? targetDurationS,
  double? targetWeight,
  String? targetWeightUnit,
  Map<String, dynamic>? last,
}) => {
  'exercise_id': 'id-$name',
  'exercise_name': name,
  'source_block_exercise_id': null,
  'position': 0,
  'tracks_reps': reps,
  'tracks_duration': duration,
  'tracks_weight': weight,
  'tracks_distance': false,
  'target_reps': targetReps,
  'target_reps_max': null,
  'target_duration_s': targetDurationS,
  'target_weight': targetWeight,
  'target_weight_unit': targetWeightUnit,
  'sides': sides,
  'lead_in_s': 5,
  'switch_sides_s': 5,
  'rest_after_exercise_s': 30,
  'notes': null,
  'last': last,
};

Map<String, dynamic> block(
  String name,
  String flow,
  int rounds,
  List<Map<String, dynamic>> exercises,
) => {
  'source_block_id': null,
  'position': 0,
  'name': name,
  'flow': flow,
  'rounds': rounds,
  'rest_between_rounds_s': 60,
  'rest_after_block_s': 90,
  'exercises': exercises,
};

Session session(List<Map<String, dynamic>> blocks) => Session.start({
  'workout_id': 'w1',
  'name': 'PT routine',
  'default_weight_unit': 'lb',
  'blocks': blocks,
});

List<String> names(Iterable<WorkoutStep> steps) => [
  for (final s in steps) '$s',
];

void doAll(Session s, int count) {
  for (var i = 0; i < count; i++) {
    s.log(s.current!, s.prefill(s.current!));
  }
}

void main() {
  group('order', () {
    test(
      'a circuit repeats the exercises each round; each side is one step',
      () {
        final s = session([
          block('Mobility', 'circuit', 2, [
            exercise('Clamshell', sides: 'each_side'),
            exercise('Bird dog', sides: 'alternating'),
          ]),
        ]);
        // An each-side step shows the side it's on next.
        expect(names(s.steps), [
          'Clamshell r1 left',
          'Bird dog r1',
          'Clamshell r2 left',
          'Bird dog r2',
        ]);
      },
    );

    test('straight sets finish one exercise before the next', () {
      final s = session([
        block('Strength', 'straight_sets', 2, [
          exercise('Squat'),
          exercise('Row'),
        ]),
      ]);
      expect(names(s.steps), ['Squat r1', 'Squat r2', 'Row r1', 'Row r2']);
    });

    test('blocks follow each other', () {
      final s = session([
        block('A', 'circuit', 1, [exercise('Plank')]),
        block('B', 'straight_sets', 1, [exercise('Squat')]),
      ]);
      expect(names(s.steps), ['Plank r1', 'Squat r1']);
    });
  });

  group('progress', () {
    test('Done logs the step and moves to the next', () {
      final s = session([
        block('Mobility', 'circuit', 2, [
          exercise('Clamshell', sides: 'each_side', targetReps: 12),
        ]),
      ]);
      expect('${s.current}', 'Clamshell r1 left');
      s.log(s.current!, s.prefill(s.current!));
      expect('${s.current}', 'Clamshell r2 left');
      doAll(s, 1);
      expect(s.allDone, isTrue);
      expect(s.blocks.first.exercises.first.status, 'done');
      expect(s.setsLogged, 4);
    });

    test('Done logs every side; a hold is logged one side at a time', () {
      final s = session([
        block('Mobility', 'circuit', 1, [
          exercise('Clamshell', sides: 'each_side', targetReps: 12),
          exercise(
            'Side plank',
            sides: 'each_side',
            reps: false,
            duration: true,
            targetDurationS: 30,
          ),
        ]),
      ]);
      final logs = s.log(s.current!, s.prefill(s.current!));
      expect([for (final l in logs) l.side], ['left', 'right']);
      expect('${s.current}', 'Side plank r1 left');
      s.logSide(s.current!, s.prefill(s.current!));
      expect('${s.current}', 'Side plank r1 right'); // same step, other side
      expect(s.current!.isDone, isFalse);
      s.logSide(s.current!, s.prefill(s.current!));
      expect(s.allDone, isTrue);
    });

    test('a side already done is left out', () {
      final s = session([
        block('Mobility', 'circuit', 1, [
          exercise('Clamshell', sides: 'each_side', targetReps: 12),
        ]),
      ]);
      final [step] = s.steps;
      s.setLog(step.exercise, 1, 'right', s.prefill(step));
      expect('$step', 'Clamshell r1 left');
      final logs = s.log(step, s.prefill(step));
      expect([for (final l in logs) l.side], ['left']);
      expect(s.allDone, isTrue);
    });

    test('where you are survives a save and reload', () {
      final s = session([
        block('Core', 'circuit', 2, [exercise('Plank'), exercise('Bug')]),
      ]);
      doAll(s, 1);
      final reloaded = Session.fromJson(s.toJson());
      expect('${reloaded.current}', 'Bug r1');
    });

    test('undo goes back to that step', () {
      final s = session([
        block('Core', 'circuit', 1, [exercise('Plank'), exercise('Bug')]),
      ]);
      final [first] = s.log(s.current!, s.prefill(s.current!));
      final [second] = s.log(s.current!, s.prefill(s.current!));
      expect(s.allDone, isTrue);
      s.undo(second);
      expect('${s.current}', 'Bug r1');
      expect(s.blocks.first.exercises[1].status, 'pending');
      s.undo(first);
      expect('${s.current}', 'Plank r1');
    });

    test('jumping ahead, then wrapping back to what was left', () {
      final s = session([
        block('Core', 'circuit', 1, [
          exercise('Plank'),
          exercise('Bug'),
          exercise('Bridge'),
        ]),
      ]);
      s.jumpTo(s.blocks.first.exercises[2]); // do Bridge first
      expect('${s.current}', 'Bridge r1');
      doAll(s, 1);
      expect('${s.current}', 'Plank r1'); // back to the start
      doAll(s, 2);
      expect(s.allDone, isTrue);
    });
  });

  group('changes for today', () {
    test('a skipped exercise has no steps and is passed over', () {
      final s = session([
        block('Core', 'circuit', 2, [exercise('Plank'), exercise('Bug')]),
      ]);
      s.skip(s.blocks.first.exercises.first);
      expect(names(s.steps), ['Bug r1', 'Bug r2']);
      expect('${s.current}', 'Bug r1');
      s.unskip(s.blocks.first.exercises.first);
      expect(s.steps, hasLength(4));
    });

    test('un-skipping goes to the missed sets now, then carries on', () {
      final s = session([
        block('Legs', 'straight', 2, [exercise('Squat'), exercise('Lunge')]),
        block('Core', 'circuit', 1, [exercise('Plank')]),
      ]);
      final squat = s.blocks.first.exercises.first;
      s.skip(squat); // by accident
      s.log(s.current!, s.prefill(s.current!)); // Lunge r1
      s.unskip(squat);
      final order = <String>[];
      while (!s.allDone) {
        order.add('${s.current}');
        doAll(s, 1);
      }
      // Not after Plank, at the end of the workout.
      expect(order, ['Squat r1', 'Squat r2', 'Lunge r2', 'Plank r1']);
    });

    test('swap puts the replacement in its place and keeps logged sets', () {
      final s = session([
        block('Mobility', 'circuit', 2, [
          exercise('Clamshell', sides: 'each_side', targetReps: 12),
          exercise('Bird dog'),
        ]),
      ]);
      // Clamshell r1 left, then it hurts.
      s.logSide(s.current!, s.prefill(s.current!));
      final clamshell = s.blocks.first.exercises.first;
      final band = s.swap(
        clamshell,
        exerciseId: 'id-band',
        exerciseName: 'Band walk',
        tracksReps: true,
        tracksDuration: false,
        tracksWeight: false,
        sides: 'both_together',
      );
      expect(clamshell.status, 'swapped_out');
      expect(clamshell.sets, hasLength(1));
      expect(band.replacesSessionExerciseId, clamshell.id);
      expect(band.targetReps, 12);
      expect('${s.current}', 'Band walk r1');
      expect(names(s.steps), [
        'Band walk r1',
        'Bird dog r1',
        'Band walk r2',
        'Bird dog r2',
      ]);
    });

    test('reordering changes the order of steps', () {
      final s = session([
        block('Core', 'circuit', 1, [exercise('Plank'), exercise('Bug')]),
      ]);
      s.move(s.blocks.first.exercises.last, -1);
      s.renumber();
      expect(names(s.steps), ['Bug r1', 'Plank r1']);
      expect([for (final e in s.blocks.first.exercises) e.position], [0, 1]);
    });
  });

  group('adding an exercise during the workout', () {
    SessionExercise addPlank(Session s, SessionBlock block) => s.addExercise(
      block,
      exerciseId: 'id-Plank',
      exerciseName: 'Plank',
      tracksReps: false,
      tracksDuration: true,
      tracksWeight: false,
      sides: 'both_together',
      targetDurationS: 30,
      duringWorkout: true,
    );

    test('in a circuit, it joins the round you are on', () {
      final s = session([
        block('Core', 'circuit', 3, [exercise('Bug'), exercise('Bird dog')]),
      ]);
      doAll(s, 3); // round 1, and Bug in round 2
      final plank = addPlank(s, s.blocks.first);
      expect(plank.firstRound, 2);
      expect('${s.current}', 'Bird dog r2');
      expect(names(s.steps.where((x) => !x.isDone)), [
        'Bird dog r2',
        'Plank r2',
        'Bug r3',
        'Bird dog r3',
        'Plank r3',
      ]);
      expect(s.rowsOf(plank).map((r) => r.$1), [2, 3]);
      doAll(s, 5);
      expect(plank.status, 'done');
      expect(s.allDone, isTrue);
    });

    test('it has the timings of the block, not your timer settings', () {
      Map<String, dynamic> timed(String name, int rest) => {
        ...exercise(name),
        'lead_in_s': 8,
        'switch_sides_s': 2,
        'rest_after_exercise_s': rest,
      };
      final s = session([
        // Bridge has a rest of its own.
        block('Core', 'circuit', 1, [
          timed('Bug', 0),
          timed('Bird dog', 0),
          timed('Bridge', 45),
        ]),
      ]);
      for (var i = 0; i < 2; i++) {
        final plank = addPlank(s, s.blocks.first);
        expect(
          (plank.leadInS, plank.switchSidesS, plank.restAfterExerciseS),
          (8, 2, 0),
        );
      }
    });

    test(
      'in an empty block, it has your timer settings and the target you gave',
      () {
        final s = Session.start({
          'name': 'PT routine',
          'default_lead_in_s': 10,
          'default_switch_sides_s': 3,
          'default_rest_after_exercise_s': 20,
          'blocks': [block('Core', 'circuit', 1, [])],
        });
        final plank = addPlank(s, s.blocks.first);
        expect(
          (plank.leadInS, plank.switchSidesS, plank.restAfterExerciseS),
          (10, 3, 20),
        );
        expect(s.prefill(s.steps.last).durationS, 30);
        final stored = Session.fromJson(s.toJson());
        expect(stored.defaultLeadInS, 10);
        expect(stored.blocks.first.exercises.last.firstRound, 1);
      },
    );

    test('a circuit not started yet does every round of it', () {
      final s = session([
        block('Warm-up', 'circuit', 1, [exercise('Cat cow')]),
        block('Core', 'circuit', 2, [exercise('Bug')]),
      ]);
      doAll(s, 1);
      expect(addPlank(s, s.blocks.last).firstRound, 1);
    });

    test('a finished circuit gets one more pass, in its last round', () {
      final s = session([
        block('Core', 'circuit', 2, [exercise('Bug')]),
        block('Stretch', 'circuit', 1, [exercise('Cat cow')]),
      ]);
      doAll(s, 2);
      final plank = addPlank(s, s.blocks.first);
      expect(plank.firstRound, 2);
      expect('${s.current}', 'Cat cow r1'); // carries on where you were
      doAll(s, 1);
      expect('${s.current}', 'Plank r2');
    });

    test('straight sets do every set of it', () {
      final s = session([
        block('Strength', 'straight_sets', 3, [
          exercise('Squat'),
          exercise('Row'),
        ]),
      ]);
      doAll(s, 4); // Squat, and Row's first set
      final plank = addPlank(s, s.blocks.first);
      expect(plank.firstRound, 1);
      expect(s.rowsOf(plank), hasLength(3));
    });

    test('after everything is done, it is what you do next', () {
      final s = session([
        block('Core', 'circuit', 1, [exercise('Bug')]),
      ]);
      doAll(s, 1);
      expect(s.allDone, isTrue);
      addPlank(s, s.blocks.first);
      expect('${s.current}', 'Plank r1');
    });
  });

  group('pre-fill', () {
    Session squat({double? target, Map<String, dynamic>? last}) => session([
      block('Strength', 'straight_sets', 3, [
        exercise(
          'Squat',
          weight: true,
          targetReps: 10,
          targetWeight: target,
          targetWeightUnit: target == null ? null : 'lb',
          last: last,
        ),
      ]),
    ]);

    test('the plan\'s target comes first', () {
      final s = squat(
        target: 35,
        last: {'reps': 8, 'weight': 50.0, 'weight_unit': 'kg'},
      );
      final v = s.prefill(s.current!);
      expect([v.reps, v.weight, v.weightUnit], [10, 35.0, 'lb']);
    });

    test('with no target: last time, then what you did this session', () {
      final s = squat(last: {'reps': 8, 'weight': 20.0, 'weight_unit': 'kg'});
      var v = s.prefill(s.current!);
      expect([v.weight, v.weightUnit], [20.0, 'kg']);
      v.weight = 22.5;
      s.log(s.current!, v);
      v = s.prefill(s.current!); // round 2 starts from round 1
      expect([v.weight, v.weightUnit], [22.5, 'kg']);
    });

    test('nothing to go on: blank weight in the account unit', () {
      final s = squat();
      final v = s.prefill(s.current!);
      expect([v.reps, v.weight, v.weightUnit], [10, null, 'lb']);
    });

    test('only tracked metrics are filled', () {
      final s = session([
        block('Core', 'circuit', 1, [
          exercise('Plank', reps: false, duration: true, targetDurationS: 30),
        ]),
      ]);
      final v = s.prefill(s.current!);
      expect(
        [v.reps, v.durationS, v.weight, v.weightUnit],
        [null, 30, null, null],
      );
    });
  });

  test(
    'a hold in each rep carries on; a timed hold goes back to its target',
    () {
      for (final (reps, expected) in [(true, 15), (false, 30)]) {
        final s = session([
          block('Core', 'circuit', 2, [
            exercise(
              'Bird dog',
              reps: reps,
              duration: true,
              targetDurationS: 30,
            ),
          ]),
        ]);
        s.log(s.current!, s.prefill(s.current!)..durationS = 15);
        expect(s.prefill(s.current!).durationS, expected);
      }
    },
  );

  test('pause, resume and finish', () {
    final s = session([
      block('Core', 'circuit', 1, [exercise('Plank')]),
    ]);
    s.pause();
    expect(s.status, 'paused');
    s.resume();
    expect(s.isRunning, isTrue);
    s.finish(now: DateTime.utc(2026, 10, 15, 8));
    expect([s.status, s.endedAt], ['completed', DateTime.utc(2026, 10, 15, 8)]);
  });

  test('a past workout done as planned logs every target', () {
    final s = session([
      block('Mobility', 'circuit', 2, [
        exercise('Clamshell', sides: 'each_side', targetReps: 12),
        exercise('Plank', reps: false, duration: true, targetDurationS: 30),
        exercise('Skipped one', targetReps: 5),
      ]),
      block('Strength', 'straight_sets', 3, [
        exercise(
          'Squat',
          weight: true,
          targetReps: 10,
          targetWeight: 35,
          targetWeightUnit: 'lb',
        ),
      ]),
    ]);
    s.skip(s.blocks[0].exercises[2]);
    s.completeAsPlanned();

    expect(s.status, 'completed');
    expect(s.endedAt, isNull); // how long it took isn't known
    expect(s.resumeSessionExerciseId, isNull);
    final [clamshell, plank, skipped] = s.blocks[0].exercises;
    final squat = s.blocks[1].exercises.single;
    expect(
      [for (final x in clamshell.sets) (x.round, x.side, x.reps)],
      [(1, 'left', 12), (1, 'right', 12), (2, 'left', 12), (2, 'right', 12)],
    );
    expect([for (final x in plank.sets) x.durationS], [30, 30]);
    expect(skipped.sets, isEmpty);
    expect(skipped.status, 'skipped');
    expect(
      [for (final x in squat.sets) (x.reps, x.weight, x.weightUnit)],
      [for (var i = 0; i < 3; i++) (10, 35.0, 'lb')],
    );
    expect([clamshell, plank, squat].every((e) => e.status == 'done'), isTrue);
    expect(
      s.blocks
          .expand((b) => b.exercises)
          .expand((e) => e.sets)
          .every((x) => x.completedAt == s.startedAt),
      isTrue,
    );
  });

  group('editing afterwards', () {
    Session done() {
      final s = session([
        block('Mobility', 'circuit', 2, [
          exercise('Clamshell', sides: 'each_side', targetReps: 12),
          exercise('Bird dog', targetReps: 10),
        ]),
      ]);
      s.completeAsPlanned();
      s.endedAt = s.startedAt.add(const Duration(minutes: 30));
      return s;
    }

    test('moving the date keeps the length and the order of sets', () {
      final s = done();
      final when = DateTime.utc(2026, 9, 1, 18);
      s.moveTo(when);
      expect(s.startedAt, when);
      expect(s.endedAt!.difference(s.startedAt), const Duration(minutes: 30));
      expect(
        s.blocks.first.exercises
            .expand((e) => e.sets)
            .every((x) => x.completedAt == when),
        isTrue,
      );
    });

    test('rows: every round and side, plus extra sets', () {
      final s = done();
      final [clamshell, birdDog] = s.blocks.first.exercises;
      expect(
        [for (final r in s.rowsOf(clamshell)) (r.$1, r.$2)],
        [(1, 'left'), (1, 'right'), (2, 'left'), (2, 'right')],
      );
      s.addSet(birdDog);
      final rows = s.rowsOf(birdDog);
      expect([for (final r in rows) r.$1], [1, 2, 3]);
      expect(rows.last.$3!.reps, 10); // like the last one
    });

    test('changing and clearing sets keeps the status right', () {
      final s = done();
      final clamshell = s.blocks.first.exercises.first;
      final rightTwo = s.rowsOf(clamshell).last.$3!;
      s.clearLog(clamshell, rightTwo);
      expect(clamshell.status, 'pending');
      expect(describeRow(s.rowsOf(clamshell).last), 'r2 right: none');

      s.setLog(clamshell, 2, 'right', Values(reps: 8));
      expect(clamshell.status, 'done');
      s.setLog(clamshell, 1, 'left', Values(reps: 9));
      expect(clamshell.sets.where((x) => x.round == 1 && x.side == 'left'), [
        isA<SetLog>().having((x) => x.reps, 'reps', 9),
      ]);
    });

    test('adding and removing exercises', () {
      final s = done();
      final block = s.blocks.first;
      final added = s.addExercise(
        block,
        exerciseId: 'id-Plank',
        exerciseName: 'Plank',
        tracksReps: false,
        tracksDuration: true,
        tracksWeight: false,
        sides: 'both_together',
      );
      expect(block.exercises.last, added);
      expect(added.status, 'pending');
      expect(s.rowsOf(added), hasLength(2)); // a row per round, not done
      s.remove(added);
      expect(block.exercises, hasLength(2));
    });

    test('removing a replacement brings back the one it replaced', () {
      final s = done();
      final birdDog = s.blocks.first.exercises[1];
      final deadBug = s.swap(
        birdDog,
        exerciseId: 'id-Dead bug',
        exerciseName: 'Dead bug',
        tracksReps: true,
        tracksDuration: false,
        tracksWeight: false,
        sides: 'both_together',
      );
      expect(birdDog.status, 'swapped_out');
      s.remove(deadBug);
      expect(birdDog.status, 'done'); // its sets were kept

      // Removing a swapped-out exercise leaves its replacement standing alone.
      final again = s.swap(
        birdDog,
        exerciseId: 'id-Dead bug',
        exerciseName: 'Dead bug',
        tracksReps: true,
        tracksDuration: false,
        tracksWeight: false,
        sides: 'both_together',
      );
      s.remove(birdDog);
      expect(again.replacesSessionExerciseId, isNull);
    });
  });
}

String describeRow((int, String?, SetLog?) row) =>
    'r${row.$1} ${row.$2}: ${row.$3?.reps ?? 'none'}';
