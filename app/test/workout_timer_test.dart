import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/timer/workout_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'flow_test.dart' show block, exercise;

/// A timer on a fake clock, recording every cue and log.
class Harness {
  Harness(List<Map<String, dynamic>> blocks)
    : session = Session.start({
        'workout_id': 'w1',
        'name': 'PT',
        'default_weight_unit': 'lb',
        'blocks': blocks,
      }) {
    timer = WorkoutTimer(
      session,
      clock: () => now,
      onLogged: logs.add,
      onCue: (cue, words) =>
          cues.add(words == null ? cue.name : '${cue.name}: $words'),
    );
  }

  final Session session;
  late final WorkoutTimer timer;
  DateTime now = DateTime.utc(2026, 10, 19, 7);
  final cues = <String>[];
  final logs = <SetLog>[];

  /// Let [seconds] pass, ticking 4 times a second as the screen does.
  void wait(double seconds) {
    for (var i = 0; i < (seconds * 4).round(); i++) {
      now = now.add(const Duration(milliseconds: 250));
      timer.tick();
    }
  }

  String? get phase => timer.phase == null
      ? null
      : '${timer.phase!.kind.name} ${timer.phase!.step}';

  /// Cues other than the countdown ticks.
  List<String> get said => cues.where((c) => c != 'tick').toList();
}

Map<String, dynamic> hold(
  String name, {
  String sides = 'both_together',
  int s = 30,
}) => exercise(
  name,
  reps: false,
  duration: true,
  targetDurationS: s,
  sides: sides,
);

void main() {
  test('an each-side hold runs itself, then rests', () {
    final h = Harness([
      block('Stretch', 'circuit', 1, [
        hold('Hamstring stretch', sides: 'each_side'),
        exercise('Bird dog', targetReps: 10),
      ]),
    ]);
    h.timer.startHold();
    expect(h.phase, 'getReady Hamstring stretch r1 left');
    h.wait(5); // lead-in is 5 s
    expect(h.phase, 'hold Hamstring stretch r1 left');
    h.wait(30);
    expect(h.logs.single.durationS, 30);
    expect(h.phase, 'switchSides Hamstring stretch r1 right');
    h.wait(5); // switch sides is 5 s, then straight into the hold
    expect(h.phase, 'hold Hamstring stretch r1 right');
    h.wait(30);
    expect(h.phase, 'rest Bird dog r1');
    h.wait(30);
    expect(h.phase, isNull); // a rep exercise waits for Done
    expect('${h.session.current}', 'Bird dog r1');
    expect(h.said, [
      'rest: Get ready. Hamstring stretch, left side',
      'go: Hamstring stretch, left side',
      'switchSides: Switch sides',
      'go: Hamstring stretch, right side',
      'rest: Rest 30 seconds. Next, Bird dog',
      'go: Bird dog',
    ]);
  });

  test('the last three seconds of every countdown tick once each', () {
    final h = Harness([
      block('Core', 'circuit', 1, [hold('Plank', s: 10)]),
    ]);
    h.timer.startHold();
    h.wait(5); // get ready: 3 ticks
    expect(h.cues.where((c) => c == 'tick'), hasLength(3));
    h.wait(10); // the hold: 3 more
    expect(h.cues.where((c) => c == 'tick'), hasLength(6));
  });

  test('Done on a rep exercise starts the rest; then the next hold starts', () {
    final h = Harness([
      block('Core', 'circuit', 1, [
        exercise('Bird dog', targetReps: 10),
        hold('Plank'),
      ]),
    ]);
    final step = h.session.current!;
    h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    expect(h.phase, 'rest Plank r1');
    h.wait(30);
    // A hold always counts you in, after a rest too.
    expect(h.phase, 'getReady Plank r1');
    h.wait(5);
    expect(h.phase, 'hold Plank r1');
  });

  test(
    'with no rest, Done on a rep exercise goes to the hold\'s get-ready',
    () {
      final h = Harness([
        block('Core', 'circuit', 1, [
          exercise('Bird dog', targetReps: 10),
          hold('Side plank', sides: 'each_side'),
        ]),
      ]);
      h.session.blocks.first.exercises.first.restAfterExerciseS = 0;
      final step = h.session.current!;
      h.session.log(step, h.session.prefill(step));
      h.timer.stepLogged(step);
      expect(h.phase, 'getReady Side plank r1 left');
      expect(h.said.last, 'rest: Get ready. Side plank, left side');
    },
  );

  test('switching sides takes as long as getting ready', () {
    final h = Harness([
      block('Core', 'circuit', 1, [hold('Side plank', sides: 'each_side')]),
    ]);
    final e = h.session.blocks.first.exercises.first;
    e.leadInS = 10;
    e.switchSidesS = 2; // no longer used
    h.timer.startHold();
    h.wait(10 + 30);
    expect(h.phase, 'switchSides Side plank r1 right');
    h.wait(9);
    expect(h.phase, 'switchSides Side plank r1 right');
    h.wait(1);
    expect(h.phase, 'hold Side plank r1 right');
  });

  test('skipping the rest before a hold goes to its get-ready', () {
    final h = Harness([
      block('Core', 'circuit', 1, [
        exercise('Bird dog', targetReps: 10),
        hold('Plank'),
      ]),
    ]);
    final step = h.session.current!;
    h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    h.wait(10);
    h.timer.finishNow(); // Skip rest
    expect(h.phase, 'getReady Plank r1');
    h.wait(5);
    expect(h.phase, 'hold Plank r1');
  });

  test('rests: between exercises, rounds and blocks', () {
    final h = Harness([
      block('A', 'circuit', 2, [
        exercise('Bug', targetReps: 10),
        exercise('Bridge', targetReps: 10),
      ]),
      block('B', 'straight_sets', 2, [exercise('Squat', targetReps: 8)]),
    ]);
    final kinds = <String>[];
    while (h.session.current != null) {
      final step = h.session.current!;
      h.session.log(step, h.session.prefill(step));
      h.timer.stepLogged(step);
      if (h.timer.phase != null) {
        kinds.add('${h.timer.phase!.kind.name} ${h.timer.phase!.totalS}');
        h.timer.finishNow(); // skip the rest
      }
    }
    expect(kinds, [
      'rest 30', // Bug -> Bridge
      'roundRest 60', // end of round 1
      'rest 30',
      'blockRest 90', // A -> B
      'roundRest 60', // straight sets: between sets of Squat
    ]);
    expect(h.said.last, 'finished: Workout complete');
  });

  test('pause holds the time; resume carries on', () {
    final h = Harness([
      block('Core', 'circuit', 1, [hold('Plank')]),
    ]);
    h.timer.startHold();
    h.wait(5);
    h.wait(10);
    h.timer.pause();
    h.wait(60); // a phone call
    expect(h.timer.remaining.inSeconds, 20);
    h.timer.resume();
    h.wait(20);
    expect(h.logs.single.durationS, 30);
  });

  test('ending a hold early logs the time held', () {
    final h = Harness([
      block('Core', 'circuit', 1, [hold('Plank')]),
    ]);
    h.timer.startHold();
    h.wait(5 + 22);
    h.timer.finishNow();
    expect(h.logs.single.durationS, 22);
  });

  test('a zero-second pause goes straight on', () {
    final h = Harness([
      block('Core', 'circuit', 1, [hold('Side plank', sides: 'each_side')]),
    ]);
    h.session.blocks.first.exercises.first.leadInS = 0;
    h.timer.startHold();
    h.wait(30);
    expect(h.phase, 'hold Side plank r1 right');
  });

  test('one Done on each-side reps logs both sides, with no switch', () {
    final h = Harness([
      block('Mobility', 'circuit', 1, [
        exercise('Clamshell', sides: 'each_side', targetReps: 12),
        exercise('Bird dog', targetReps: 10),
      ]),
    ]);
    final step = h.session.current!;
    final logs = h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    expect([for (final l in logs) l.side], ['left', 'right']);
    expect(h.phase, 'rest Bird dog r1');
    expect(h.said, isNot(contains('switchSides: Switch sides')));
  });

  test('rounds and blocks end with their own cues and words', () {
    final h = Harness([
      block('Warm-up', 'circuit', 2, [exercise('Bug', targetReps: 10)]),
      block('Legs', 'straight_sets', 2, [exercise('Squat', targetReps: 8)]),
    ]);
    while (h.session.current != null) {
      final step = h.session.current!;
      h.session.log(step, h.session.prefill(step));
      h.timer.stepLogged(step);
      if (h.timer.phase != null) h.timer.finishNow();
    }
    expect(h.said.where((c) => !c.startsWith('go')), [
      'roundEnd: Round 1 done. Rest 60 seconds. Round 2 of 2 next',
      'blockEnd: Warm-up done. Rest 90 seconds. Next, Legs',
      'roundEnd: Set 1 done. Rest 60 seconds. Set 2 of 2 next',
      'finished: Workout complete',
    ]);
  });

  test('a boundary rest knows what was done and what is next', () {
    final h = Harness([
      block('Warm-up', 'circuit', 1, [exercise('Bug', targetReps: 10)]),
      block('Core', 'circuit', 3, [exercise('Bridge', targetReps: 10)]),
    ]);
    final step = h.session.current!;
    h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    final b = h.timer.phase!.boundary!;
    expect(b.doneLabel, 'Warm-up done');
    expect(b.nextLabel, 'Next: Core');
  });

  test('a round with no rest is still marked, with a brief banner', () {
    final h = Harness([
      block('Core', 'circuit', 2, [exercise('Bug', targetReps: 10)]),
    ]);
    h.session.blocks.first.restBetweenRoundsS = 0;
    final step = h.session.current!;
    h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    expect(h.timer.phase, isNull); // reps wait for Done, as before
    expect(h.timer.banner?.doneLabel, 'Round 1 done');
    expect(h.said, ['roundEnd: Round 1 done. Round 2 of 2 next. Bug']);
    h.wait(2);
    expect(h.timer.banner?.doneLabel, 'Round 1 done');
    h.wait(1);
    expect(h.timer.banner, isNull);
  });

  test('a hold after a block with no rest gets its get-ready', () {
    final h = Harness([
      block('Warm-up', 'circuit', 1, [exercise('Bug', targetReps: 10)]),
      block('Core', 'circuit', 1, [hold('Plank')]),
    ]);
    h.session.blocks.first.restAfterBlockS = 0;
    final step = h.session.current!;
    h.session.log(step, h.session.prefill(step));
    h.timer.stepLogged(step);
    expect(h.phase, 'getReady Plank r1');
    expect(h.timer.banner?.doneLabel, 'Warm-up done');
    h.wait(5);
    expect(h.phase, 'hold Plank r1');
    expect(h.said, ['blockEnd: Warm-up done. Next, Core. Plank', 'go: Plank']);
  });
}
