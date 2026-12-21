/// How a session is worked through, one step at a time.
///
/// A step is one thing to do: an exercise, in a round. A circuit goes A, B,
/// C, then repeats; straight sets do every round of A, then B. Skipped and
/// swapped-out exercises have no steps, and one added partway through a
/// circuit has none in the rounds before it joined.
///
/// An each-side exercise is still one step, logged once per side: one Done
/// logs both sides of a rep exercise, and a hold's timer does left, then
/// right. A step is done when every side has a set log.
///
/// Everything here works on a [Session] in place; the caller saves it.
library;

import '../models/exercise.dart';
import '../models/resistance.dart';
import 'session.dart';

class WorkoutStep {
  WorkoutStep(this.block, this.exercise, this.round);

  final SessionBlock block;
  final SessionExercise exercise;
  final int round;

  /// What gets logged: 'left' and 'right' for each-side exercises, else one
  /// log with no side.
  List<String?> get sides => sidesOf(exercise);

  SetLog? logFor(String? side) => exercise.sets
      .where((s) => s.round == round && s.side == side)
      .firstOrNull;

  /// The sides not logged yet, in order.
  List<String?> get sidesLeft => [
    for (final side in sides)
      if (logFor(side) == null) side,
  ];

  /// The side to do next: 'left' or 'right' on an each-side exercise, else
  /// null.
  String? get side => sidesLeft.firstOrNull;

  bool get isDone => sidesLeft.isEmpty;

  bool sameAs(WorkoutStep other) =>
      exercise.id == other.exercise.id && round == other.round;

  @override
  String toString() =>
      '${exercise.exerciseName} r$round${side == null ? '' : ' $side'}';
}

/// The values to log for a step.
class Values {
  Values({
    this.reps,
    this.durationS,
    this.weight,
    this.weightUnit,
    this.bandId,
    this.resistance,
  });

  int? reps;
  int? durationS;
  double? weight;
  String? weightUnit;
  String? bandId;

  /// What it's done with, for an exercise with a choice.
  String? resistance;
}

/// A timed hold: duration only, with a target. Anything with reps waits for
/// Done.
bool isHold(WorkoutStep step) {
  final e = step.exercise;
  return e.tracksDuration && !e.tracksReps && (e.targetDurationS ?? 0) > 0;
}

bool isActive(SessionExercise e) =>
    e.status != 'skipped' && e.status != 'swapped_out';

List<String?> sidesOf(SessionExercise e) =>
    e.sides == 'each_side' ? ['left', 'right'] : [null];

extension SessionFlow on Session {
  /// Every step, in the order they're done.
  List<WorkoutStep> get steps => [
    for (final block in blocks)
      if (block.flow == 'circuit')
        for (var round = 1; round <= block.rounds; round++)
          for (final e in block.exercises.where(
            (e) => isActive(e) && e.firstRound <= round,
          ))
            WorkoutStep(block, e, round)
      else
        for (final e in block.exercises.where(isActive))
          for (var round = e.firstRound; round <= block.rounds; round++)
            WorkoutStep(block, e, round),
  ];

  /// Where you are: the resume point if it's still to do, else the first
  /// step not done yet. Null when everything is done.
  WorkoutStep? get current {
    final all = steps;
    final resume = all
        .where(
          (s) =>
              s.exercise.id == resumeSessionExerciseId &&
              s.round == resumeRound,
        )
        .firstOrNull;
    if (resume != null && !resume.isDone) return resume;
    return all.where((s) => !s.isDone).firstOrNull;
  }

  bool get allDone => current == null;

  /// The next step to do after [step], wrapping around to anything left
  /// earlier (e.g. after jumping ahead).
  WorkoutStep? nextAfter(WorkoutStep step) {
    final all = steps;
    final index = all.indexWhere((s) => s.sameAs(step));
    final later = all.skip(index + 1).where((s) => !s.isDone);
    return later.firstOrNull ?? all.where((s) => !s.isDone).firstOrNull;
  }

  void _resumeAt(WorkoutStep? step) {
    resumeSessionExerciseId = step?.exercise.id;
    resumeRound = step?.round;
    resumeSide = step?.side;
  }

  /// What Done should log. Reps, weight and band carry on from what you
  /// logged earlier in this session, so a change in one round flows to the
  /// next; before that, the plan's target, else what you did last time. So does
  /// a hold in each rep, but a timed hold always starts at its target:
  /// stopping one short isn't a new plan. A band with none of those is left for the screen to start at the
  /// lightest of its set. After switching to another resistance, only sets
  /// done with that one carry on.
  Values prefill(WorkoutStep step) => prefillFor(step.exercise);

  /// [prefill], for whichever of [e]'s sets comes next.
  Values prefillFor(SessionExercise e) {
    final logged = [...e.sets]
      ..sort((a, b) => a.completedAt.compareTo(b.completedAt));
    final earlier = logged
        .where((s) => s.resistance == e.resistance)
        .lastOrNull;
    final last = e.last;
    final earlierWeight = earlier?.weight;
    return Values(
      resistance: e.resistance,
      reps: e.tracksReps
          ? earlier?.reps ??
                e.targetReps ??
                last?.reps ??
                logged.lastOrNull?.reps
          : null,
      durationS: e.tracksDuration
          ? (e.tracksReps ? earlier?.durationS : null) ??
                e.targetDurationS ??
                earlier?.durationS ??
                last?.durationS
          : null,
      weight: e.tracksWeight
          ? earlierWeight ?? e.weightTarget ?? last?.weight ?? e.noWeight
          : null,
      weightUnit: e.tracksWeight
          ? (earlierWeight != null ? earlier!.weightUnit : null) ??
                (e.weightTarget != null ? e.targetWeightUnit : null) ??
                last?.weightUnit ??
                defaultWeightUnit
          : null,
      bandId: e.tracksBand
          ? earlier?.bandId ?? e.targetBandId ?? last?.bandId
          : null,
    );
  }

  /// Log every side of [step] still to do, and move on: what Done does.
  /// Returns the new logs, for undo.
  List<SetLog> log(WorkoutStep step, Values values, {DateTime? now}) => [
    for (final _ in step.sidesLeft) logSide(step, values, now: now),
  ];

  /// Log the next side of [step]: a hold's timer does one side at a time.
  /// Moves on once every side is done.
  SetLog logSide(WorkoutStep step, Values values, {DateTime? now}) {
    final log = SetLog(
      id: newId(),
      round: step.round,
      side: step.side,
      reps: values.reps,
      durationS: values.durationS,
      weight: values.weight,
      weightUnit: values.weight == null ? null : values.weightUnit,
      bandId: values.bandId,
      resistance: values.resistance,
      completedAt: (now ?? DateTime.now()).toUtc(),
    );
    step.exercise.sets.add(log);
    _updateStatus(step.exercise);
    _resumeAt(step.isDone ? nextAfter(step) : step);
    return log;
  }

  /// Log every step that's still to do at its target, and finish: a workout
  /// done earlier as planned, logged afterwards. How long it took isn't
  /// known, so it has no end time.
  void completeAsPlanned() {
    for (final step in steps.where((s) => !s.isDone)) {
      log(step, prefill(step), now: startedAt);
    }
    _resumeAt(null);
    status = 'completed';
  }

  /// Take back a log, and go back to that step.
  void undo(SetLog log) {
    for (final e in blocks.expand((b) => b.exercises)) {
      if (e.sets.remove(log)) {
        _updateStatus(e);
        resumeSessionExerciseId = e.id;
        resumeRound = log.round;
        resumeSide = log.side;
        return;
      }
    }
  }

  void _updateStatus(SessionExercise e) {
    if (!isActive(e)) return;
    final mine = steps.where((s) => s.exercise.id == e.id);
    e.status = mine.isNotEmpty && mine.every((s) => s.isDone)
        ? 'done'
        : 'pending';
  }

  /// Go to an exercise's first step that's still to do.
  void jumpTo(SessionExercise e) {
    final step = steps
        .where((s) => s.exercise.id == e.id && !s.isDone)
        .firstOrNull;
    if (step != null) _resumeAt(step);
  }

  /// Leave an exercise out today. Its logged sets are kept.
  void skip(SessionExercise e) {
    final here = current;
    e.status = 'skipped';
    if (here?.exercise.id == e.id) _resumeAt(nextAfter(here!));
  }

  /// Bring a skipped exercise back, and go to its first set still to do,
  /// so the ones you missed come now rather than after everything else.
  void unskip(SessionExercise e) {
    e.status = 'pending';
    _updateStatus(e);
    jumpTo(e);
  }

  /// [swap] for [picked] from the exercise list: its own metrics and defaults.
  SessionExercise swapFor(SessionExercise original, Exercise picked) => swap(
    original,
    exerciseId: picked.id,
    exerciseName: picked.name,
    tracksReps: picked.tracksReps,
    tracksDuration: picked.tracksDuration,
    tracksWeight: picked.tracksWeight,
    sides: picked.defaultSides,
    bandKindId: picked.bandKindId,
    resistance: picked.defaultResistance,
    resistances: picked.resistances,
    lasts: picked.lasts,
  );

  /// Do [replacement] instead of [original] today. The replacement takes the
  /// original's place, sides and timings, with its own metrics; the
  /// original keeps any sets already logged.
  SessionExercise swap(
    SessionExercise original, {
    required String exerciseId,
    required String exerciseName,
    required bool tracksReps,
    required bool tracksDuration,
    required bool tracksWeight,
    required String sides,
    String? bandKindId,
    String? resistance,
    List<String> resistances = const [],
    Map<String, LastTime> lasts = const {},
  }) {
    final block = blocks.firstWhere((b) => b.exercises.contains(original));
    final wasCurrent = current?.exercise.id == original.id;
    // With a choice, what you're already using if it can be done with that.
    final using = resistances.contains(original.resistance)
        ? original.resistance
        : resistance;
    final replacement = SessionExercise(
      id: newId(),
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      position: original.position,
      sides: sides,
      tracksReps: tracksReps,
      tracksDuration: tracksDuration,
      tracksWeight: using == null ? tracksWeight : isWeighted(using),
      tracksBand: using == null ? bandKindId != null : using == 'band',
      bandKindId: bandKindId,
      resistance: using,
      resistances: resistances,
      lasts: lasts,
      last: lasts[using ?? ''],
      // The same band, if it's from the same set.
      targetBandId: bandKindId == original.bandKindId
          ? original.targetBandId
          : null,
      targetReps: tracksReps ? original.targetReps : null,
      targetRepsMax: tracksReps ? original.targetRepsMax : null,
      targetDurationS: tracksDuration ? original.targetDurationS : null,
      leadInS: original.leadInS,
      switchSidesS: original.switchSidesS,
      restAfterExerciseS: original.restAfterExerciseS,
      replacesSessionExerciseId: original.id,
    );
    original.status = 'swapped_out';
    block.exercises.insert(block.exercises.indexOf(original) + 1, replacement);
    if (wasCurrent) jumpTo(replacement);
    return replacement;
  }

  // Editing afterwards

  /// Say it happened at [when]: the end and every set move by the same
  /// amount, so the length and the order of sets stay as they were.
  void moveTo(DateTime when) {
    final by = when.toUtc().difference(startedAt);
    startedAt = startedAt.add(by);
    endedAt = endedAt?.add(by);
    for (final set in blocks.expand((b) => b.exercises).expand((e) => e.sets)) {
      set.completedAt = set.completedAt.add(by);
    }
  }

  /// What was done in each round and side of [e]: every step, plus any
  /// extra sets, in order. The log is null where nothing was logged.
  List<(int round, String? side, SetLog? log)> rowsOf(SessionExercise e) {
    final block = blocks.firstWhere((b) => b.exercises.contains(e));
    final keys = <(int, String?)>{
      if (isActive(e))
        for (var round = e.firstRound; round <= block.rounds; round++)
          for (final side in sidesOf(e)) (round, side),
      for (final s in e.sets) (s.round, s.side),
    };
    int sideOrder(String? side) => side == 'right' ? 1 : 0;
    return [
      for (final (round, side)
          in keys.toList()..sort(
            (a, b) => a.$1 != b.$1
                ? a.$1.compareTo(b.$1)
                : sideOrder(a.$2).compareTo(sideOrder(b.$2)),
          ))
        (
          round,
          side,
          e.sets.where((s) => s.round == round && s.side == side).firstOrNull,
        ),
    ];
  }

  /// Log, or change, what was done in a round and side of [e].
  void setLog(SessionExercise e, int round, String? side, Values values) {
    final log = e.sets
        .where((s) => s.round == round && s.side == side)
        .firstOrNull;
    if (log == null) {
      e.sets.add(
        SetLog(
          id: newId(),
          round: round,
          side: side,
          reps: values.reps,
          durationS: values.durationS,
          weight: values.weight,
          weightUnit: values.weight == null ? null : values.weightUnit,
          bandId: values.bandId,
          resistance: values.resistance,
          completedAt: _lastSetTime(e) ?? endedAt ?? startedAt,
        ),
      );
    } else {
      log
        ..reps = values.reps
        ..durationS = values.durationS
        ..weight = values.weight
        ..weightUnit = values.weight == null ? null : values.weightUnit
        ..bandId = values.bandId
        ..resistance = values.resistance;
    }
    _updateStatus(e);
  }

  DateTime? _lastSetTime(SessionExercise e) =>
      (e.sets.map((s) => s.completedAt).toList()..sort()).lastOrNull;

  /// Take back what was logged in a round and side.
  void clearLog(SessionExercise e, SetLog log) {
    e.sets.remove(log);
    _updateStatus(e);
  }

  /// One more set than planned, like the last one: a round on each side
  /// for each-side exercises.
  void addSet(SessionExercise e) {
    final rows = rowsOf(e);
    final round = rows.isEmpty ? 1 : rows.last.$1 + 1;
    final last =
        (e.sets.where((s) => s.resistance == e.resistance).toList()
              ..sort((a, b) => a.completedAt.compareTo(b.completedAt)))
            .lastOrNull;
    for (final side in sidesOf(e)) {
      setLog(
        e,
        round,
        side,
        Values(
          reps: e.tracksReps ? last?.reps ?? e.targetReps : null,
          durationS: e.tracksDuration
              ? last?.durationS ?? e.targetDurationS
              : null,
          weight: e.tracksWeight
              ? last?.weight ?? e.weightTarget ?? e.noWeight
              : null,
          weightUnit: e.tracksWeight
              ? last?.weightUnit ?? e.targetWeightUnit ?? defaultWeightUnit
              : null,
          bandId: e.tracksBand ? last?.bandId ?? e.targetBandId : null,
          resistance: e.resistance,
        ),
      );
    }
  }

  /// Add an exercise that wasn't in the plan to the end of [block], with
  /// nothing logged yet. [duringWorkout] gives it the block's timings and, in
  /// a circuit, has it join the round you're on; afterwards it needs neither.
  SessionExercise addExercise(
    SessionBlock block, {
    required String exerciseId,
    required String exerciseName,
    required bool tracksReps,
    required bool tracksDuration,
    required bool tracksWeight,
    required String sides,
    int? targetReps,
    int? targetRepsMax,
    int? targetDurationS,
    double? targetWeight,
    String? targetWeightUnit,
    String? bandKindId,
    String? targetBandId,
    String? resistance,
    List<String> resistances = const [],
    Map<String, LastTime> lasts = const {},
    String? notes,
    bool duringWorkout = false,
  }) {
    final added = SessionExercise(
      id: newId(),
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      position: block.exercises.length,
      sides: sides,
      tracksReps: tracksReps,
      tracksDuration: tracksDuration,
      tracksWeight: tracksWeight,
      targetReps: targetReps,
      targetRepsMax: targetRepsMax,
      targetDurationS: targetDurationS,
      targetWeight: targetWeight,
      targetWeightUnit: targetWeight == null ? null : targetWeightUnit,
      tracksBand: resistance == null
          ? bandKindId != null
          : resistance == 'band',
      bandKindId: bandKindId,
      targetBandId: bandKindId == null ? null : targetBandId,
      resistance: resistance,
      resistances: resistances,
      lasts: lasts,
      last: lasts[resistance ?? ''],
      notes: notes,
      leadInS: duringWorkout
          ? _usual(block, (e) => e.leadInS) ?? defaultLeadInS
          : 0,
      switchSidesS: duringWorkout
          ? _usual(block, (e) => e.switchSidesS) ?? defaultSwitchSidesS
          : 0,
      restAfterExerciseS: duringWorkout
          ? _usual(block, (e) => e.restAfterExerciseS) ??
                defaultRestAfterExerciseS
          : 0,
      firstRound: duringWorkout ? _roundNow(block) : 1,
    );
    block.exercises.add(added);
    return added;
  }

  /// The timing most of [block]'s exercises have (the later one on a tie), so
  /// one exercise with its own setting doesn't decide. Null if it has none.
  int? _usual(SessionBlock block, int Function(SessionExercise) timing) {
    final counts = <int, int>{};
    int? usual;
    for (final e in block.exercises) {
      if (e.status == 'swapped_out') continue; // its replacement counts
      final value = timing(e);
      final count = counts[value] = (counts[value] ?? 0) + 1;
      if (usual == null || count >= counts[usual]!) usual = value;
    }
    return usual;
  }

  /// The round [block] is on: where you are, if that's in it; else its first
  /// round with something still to do. A circuit not started yet is on round
  /// 1, and one already finished on its last round, so an exercise added to
  /// it is one more pass.
  int _roundNow(SessionBlock block) {
    if (block.flow != 'circuit') return 1;
    final here = current;
    if (here != null && here.block == block) return here.round;
    final mine = steps.where((s) => s.block == block);
    if (!mine.any((s) => s.isDone)) return 1;
    return mine.where((s) => !s.isDone).firstOrNull?.round ?? block.rounds;
  }

  /// Take an exercise out altogether, with what was logged for it. If it
  /// had replaced another, that one is back.
  void remove(SessionExercise e) {
    final block = blocks.firstWhere((b) => b.exercises.contains(e));
    block.exercises.remove(e);
    final original = block.exercises
        .where((o) => o.id == e.replacesSessionExerciseId)
        .firstOrNull;
    if (original != null && original.status == 'swapped_out') {
      original.status = 'pending';
      _updateStatus(original);
    }
    // A replacement for it now replaces nothing.
    for (final other in blocks.expand((b) => b.exercises)) {
      if (other.replacesSessionExerciseId == e.id) {
        other.replacesSessionExerciseId = null;
      }
    }
  }

  /// Move an exercise up (-1) or down (+1) within its block for today.
  void move(SessionExercise e, int delta) {
    final list = blocks.firstWhere((b) => b.exercises.contains(e)).exercises;
    final from = list.indexOf(e);
    final to = (from + delta).clamp(0, list.length - 1);
    list.insert(to, list.removeAt(from));
  }

  /// Make positions match the order on screen, before saving.
  void renumber() {
    for (final (i, block) in blocks.indexed) {
      block.position = i;
      for (final (j, e) in block.exercises.indexed) {
        e.position = j;
      }
    }
  }

  void pause() => status = 'paused';

  void resume() => status = 'in_progress';

  void finish({DateTime? now}) {
    status = 'completed';
    endedAt = (now ?? DateTime.now()).toUtc();
  }

  /// How much of the plan was done, counted as the API does for History:
  /// each exercise once per round, skipped ones included (swapped-out ones
  /// are replaced), done when every side of that round is logged.
  ({int done, int planned}) get roundsProgress {
    var done = 0, planned = 0;
    for (final block in blocks) {
      for (final e in block.exercises) {
        if (e.status == 'swapped_out') continue;
        for (var round = e.firstRound; round <= block.rounds; round++) {
          planned++;
          if (sidesOf(e).every(
            (side) => e.sets.any((s) => s.round == round && s.side == side),
          )) {
            done++;
          }
        }
      }
    }
    return (done: done, planned: planned);
  }

  /// Every logged set so far.
  int get setsLogged =>
      blocks.expand((b) => b.exercises).fold(0, (n, e) => n + e.sets.length);
}
