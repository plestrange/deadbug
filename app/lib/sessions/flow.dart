/// How a session is worked through, one step at a time.
///
/// A step is one thing to do: an exercise, in a round, on a side. A circuit
/// goes A, B, C, then repeats; straight sets do every round of A, then B. An
/// each-side exercise is two steps, left then right. Skipped and swapped-out
/// exercises have no steps. A step is done when it has a set log.
///
/// Everything here works on a [Session] in place; the caller saves it.
library;

import 'session.dart';

class WorkoutStep {
  WorkoutStep(this.block, this.exercise, this.round, this.side);

  final SessionBlock block;
  final SessionExercise exercise;
  final int round;

  /// 'left' or 'right' for each-side exercises; null otherwise.
  final String? side;

  bool sameAs(WorkoutStep other) =>
      exercise.id == other.exercise.id &&
      round == other.round &&
      side == other.side;

  SetLog? get log => exercise.sets
      .where((s) => s.round == round && s.side == side)
      .firstOrNull;

  bool get isDone => log != null;

  @override
  String toString() =>
      '${exercise.exerciseName} r$round${side == null ? '' : ' $side'}';
}

/// The values to log for a step.
class Values {
  Values({this.reps, this.durationS, this.weight, this.weightUnit});

  int? reps;
  int? durationS;
  double? weight;
  String? weightUnit;
}

bool isActive(SessionExercise e) =>
    e.status != 'skipped' && e.status != 'swapped_out';

List<String?> _sides(SessionExercise e) =>
    e.sides == 'each_side' ? ['left', 'right'] : [null];

extension SessionFlow on Session {
  /// Every step, in the order they're done.
  List<WorkoutStep> get steps => [
    for (final block in blocks)
      if (block.flow == 'circuit')
        for (var round = 1; round <= block.rounds; round++)
          for (final e in block.exercises.where(isActive))
            for (final side in _sides(e)) WorkoutStep(block, e, round, side)
      else
        for (final e in block.exercises.where(isActive))
          for (var round = 1; round <= block.rounds; round++)
            for (final side in _sides(e)) WorkoutStep(block, e, round, side),
  ];

  /// Where you are: the resume point if it's still to do, else the first
  /// step not done yet. Null when everything is done.
  WorkoutStep? get current {
    final all = steps;
    final resume = all
        .where(
          (s) =>
              s.exercise.id == resumeSessionExerciseId &&
              s.round == resumeRound &&
              s.side == resumeSide,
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

  /// What Done should log: the plan's target, else what you logged earlier
  /// in this session, else what you did last time.
  Values prefill(WorkoutStep step) {
    final e = step.exercise;
    final earlier = ([
      ...e.sets,
    ]..sort((a, b) => a.completedAt.compareTo(b.completedAt))).lastOrNull;
    final last = e.last;
    return Values(
      reps: e.tracksReps ? e.targetReps ?? earlier?.reps ?? last?.reps : null,
      durationS: e.tracksDuration
          ? e.targetDurationS ?? earlier?.durationS ?? last?.durationS
          : null,
      weight: e.tracksWeight
          ? e.targetWeight ?? earlier?.weight ?? last?.weight
          : null,
      weightUnit: e.tracksWeight
          ? (e.targetWeight != null ? e.targetWeightUnit : null) ??
                earlier?.weightUnit ??
                last?.weightUnit ??
                defaultWeightUnit
          : null,
    );
  }

  /// Log [step] as done and move on. Returns the new log, for undo.
  SetLog log(WorkoutStep step, Values values, {DateTime? now}) {
    final log = SetLog(
      id: newId(),
      round: step.round,
      side: step.side,
      reps: values.reps,
      durationS: values.durationS,
      weight: values.weight,
      weightUnit: values.weight == null ? null : values.weightUnit,
      completedAt: (now ?? DateTime.now()).toUtc(),
    );
    step.exercise.sets.add(log);
    _updateStatus(step.exercise);
    _resumeAt(nextAfter(step));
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

  void unskip(SessionExercise e) {
    e.status = 'pending';
    _updateStatus(e);
  }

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
  }) {
    final block = blocks.firstWhere((b) => b.exercises.contains(original));
    final wasCurrent = current?.exercise.id == original.id;
    final replacement = SessionExercise(
      id: newId(),
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      position: original.position,
      sides: sides,
      tracksReps: tracksReps,
      tracksDuration: tracksDuration,
      tracksWeight: tracksWeight,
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

  /// Every logged set so far.
  int get setsLogged =>
      blocks.expand((b) => b.exercises).fold(0, (n, e) => n + e.sets.length);
}
