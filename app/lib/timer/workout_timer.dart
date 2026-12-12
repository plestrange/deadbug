/// The automatic timer flow for a session.
///
/// A timed hold runs itself: a get-ready countdown, the hold, an automatic
/// log, a switch-sides countdown (as long as get ready), the other side,
/// then a rest. A rep exercise waits for Done (one Done for both sides),
/// then the rest starts. Every hold starts with its get-ready countdown,
/// after a rest too, so there's always time to get into position; a rep
/// exercise waits.
///
/// Time comes from [clock] and moves on when [tick] is called, so tests can
/// run the whole flow without waiting.
library;

import 'package:flutter/foundation.dart';

import '../sessions/flow.dart';
import '../sessions/session.dart';

enum PhaseKind { getReady, hold, switchSides, rest, roundRest, blockRest }

/// Sounds (and optional spoken words) the timer asks for. [roundEnd] and
/// [blockEnd] mark a boundary, rest or no rest.
enum Cue { tick, go, switchSides, rest, roundEnd, blockEnd, finished }

/// Crossing from one round, or block, to the next.
class Boundary {
  Boundary(this.kind, this.done, this.next, this.at);

  /// [PhaseKind.roundRest] or [PhaseKind.blockRest].
  final PhaseKind kind;
  final WorkoutStep done;
  final WorkoutStep next;
  final DateTime at;

  bool get isBlock => kind == PhaseKind.blockRest;

  /// "Round", or "Set" in straight sets.
  String get roundWord => done.block.flow == 'circuit' ? 'Round' : 'Set';

  /// "Round" or "Set" for the block coming up.
  String get roundWordAfter => next.block.flow == 'circuit' ? 'Round' : 'Set';

  /// "Round 1 done", or "Warm-up done".
  String get doneLabel =>
      isBlock ? '${done.block.name} done' : '$roundWord ${done.round} done';

  /// "Round 2 of 3 next", or "Next: Core".
  String get nextLabel => isBlock
      ? 'Next: ${next.block.name}'
      : '$roundWord ${next.round} of ${next.block.rounds} next';
}

class Phase {
  Phase(this.kind, this.step, this.totalS, this.endsAt, {this.boundary});

  final PhaseKind kind;

  /// The step being held, or the one coming up after a pause.
  final WorkoutStep step;

  /// Set when this pause is between rounds or blocks.
  final Boundary? boundary;
  final int totalS;
  DateTime endsAt;

  /// Set while paused: the time that was left.
  Duration? pausedWith;

  /// A rest. Getting ready, switching sides and holding are about the
  /// exercise in front of you.
  bool get isPause =>
      kind != PhaseKind.hold &&
      kind != PhaseKind.getReady &&
      kind != PhaseKind.switchSides;

  /// A countdown into a hold: get ready, or switch sides.
  bool get isLeadIn =>
      kind == PhaseKind.getReady || kind == PhaseKind.switchSides;
}

/// The pause after finishing [done], before [next]. Switching sides only
/// counts down before a hold, which starts by itself; reps wait for Done
/// anyway. It's the same problem as getting ready, so it takes as long.
(PhaseKind, int) pauseBetween(WorkoutStep done, WorkoutStep next) {
  final sameExercise = next.exercise.id == done.exercise.id;
  if (sameExercise && next.round == done.round) {
    return (PhaseKind.switchSides, isHold(next) ? next.exercise.leadInS : 0);
  }
  if (!identical(next.block, done.block)) {
    return (PhaseKind.blockRest, done.block.restAfterBlockS);
  }
  final newRound = done.block.flow == 'circuit'
      ? next.round != done.round
      : sameExercise; // straight sets: rest between sets of one exercise
  return newRound
      ? (PhaseKind.roundRest, done.block.restBetweenRoundsS)
      : (PhaseKind.rest, done.exercise.restAfterExerciseS);
}

class WorkoutTimer extends ChangeNotifier {
  WorkoutTimer(
    this.session, {
    required this.onLogged,
    required this.onCue,
    this.valuesFor,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Session session;

  /// Called after the timer logs a hold, so the session gets saved.
  final void Function(SetLog log) onLogged;
  final void Function(Cue cue, String? words) onCue;

  /// What a hold logs besides its time; the session's prefill if null.
  final Values Function(WorkoutStep step)? valuesFor;
  final DateTime Function() _clock;

  Phase? _phase;
  int? _lastTickSecond;
  Boundary? _banner;

  /// How long a boundary with no rest is announced on screen.
  static const bannerTime = Duration(seconds: 3);

  /// What's counting down now, if anything.
  Phase? get phase => _phase;

  /// A boundary crossed with no rest, shown briefly in place of a rest.
  Boundary? get banner {
    final b = _banner;
    if (b == null || _clock().difference(b.at) >= bannerTime) return null;
    return b;
  }

  bool get isPaused => _phase?.pausedWith != null;

  Duration get remaining {
    final p = _phase;
    if (p == null) return Duration.zero;
    if (p.pausedWith != null) return p.pausedWith!;
    final left = p.endsAt.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  /// Start the current step's hold, with the get-ready countdown first.
  void startHold() {
    final step = session.current;
    if (step == null || !isHold(step) || _phase != null) return;
    final leadIn = step.exercise.leadInS;
    if (leadIn > 0) {
      _begin(PhaseKind.getReady, step, leadIn);
      onCue(Cue.rest, 'Get ready. ${_name(step)}');
    } else {
      _beginHold(step);
    }
  }

  /// A rep exercise is done (logged by the caller); start the pause after it.
  void stepLogged(WorkoutStep done) {
    _phase = null;
    _banner = null;
    _afterStep(done);
  }

  /// End the current countdown now: skip a rest, or end a hold early (it's
  /// logged with the time actually held). A rest skipped before a hold goes
  /// to its get-ready countdown, since the rest was cut short.
  void finishNow() {
    final p = _phase;
    if (p == null) return;
    if (p.kind == PhaseKind.hold) {
      final held = p.totalS - remaining.inSeconds;
      _logHold(p.step, held);
    } else if (_isRest(p.kind) && _holdIsNext) {
      _phase = null;
      startHold();
    } else {
      _complete(p);
    }
  }

  bool get _holdIsNext {
    final next = session.current;
    return next != null && isHold(next);
  }

  static bool _isRest(PhaseKind kind) =>
      kind == PhaseKind.rest ||
      kind == PhaseKind.roundRest ||
      kind == PhaseKind.blockRest;

  void pause() {
    final p = _phase;
    if (p == null || p.pausedWith != null) return;
    p.pausedWith = remaining;
    notifyListeners();
  }

  void resume() {
    final p = _phase;
    if (p?.pausedWith == null) return;
    p!.endsAt = _clock().add(p.pausedWith!);
    p.pausedWith = null;
    notifyListeners();
  }

  /// Stop counting, e.g. after jumping to another exercise.
  void cancel() {
    _phase = null;
    _banner = null;
    notifyListeners();
  }

  /// Move time on: beeps for the last three seconds, and the next phase when
  /// this one ends.
  void tick() {
    if (_banner != null && banner == null) {
      _banner = null;
      notifyListeners();
    }
    final p = _phase;
    if (p == null || p.pausedWith != null) return;
    final left = remaining;
    if (left == Duration.zero) {
      _complete(p);
      return;
    }
    final second = (left.inMilliseconds / 1000).ceil();
    if (second <= 3 && second != _lastTickSecond) {
      _lastTickSecond = second;
      onCue(Cue.tick, null);
    }
    notifyListeners();
  }

  void _begin(
    PhaseKind kind,
    WorkoutStep step,
    int seconds, {
    Boundary? boundary,
  }) {
    _phase = Phase(
      kind,
      step,
      seconds,
      _clock().add(Duration(seconds: seconds)),
      boundary: boundary,
    );
    _lastTickSecond = null;
    notifyListeners();
  }

  void _beginHold(WorkoutStep step, {bool cue = true}) {
    _begin(PhaseKind.hold, step, step.exercise.targetDurationS!);
    if (cue) onCue(Cue.go, _name(step));
  }

  void _complete(Phase p) {
    _phase = null;
    switch (p.kind) {
      case PhaseKind.getReady:
        _beginHold(p.step);
      case PhaseKind.hold:
        _logHold(p.step, p.totalS);
      case PhaseKind.switchSides:
        _beginHold(p.step);
      default:
        // A rest is over: a hold counts you in; a rep exercise waits.
        final next = session.current;
        if (next != null && isHold(next)) {
          startHold();
        } else {
          onCue(Cue.go, next == null ? null : _name(next));
          notifyListeners();
        }
    }
  }

  void _logHold(WorkoutStep step, int seconds) {
    final values = (valuesFor ?? session.prefill)(step)..durationS = seconds;
    final log = session.logSide(step, values, now: _clock());
    _phase = null;
    onLogged(log);
    _afterStep(step);
  }

  void _afterStep(WorkoutStep done) {
    final next = session.current;
    if (next == null) {
      onCue(Cue.finished, 'Workout complete');
      notifyListeners();
      return;
    }
    final (kind, seconds) = pauseBetween(done, next);
    final boundary = kind == PhaseKind.roundRest || kind == PhaseKind.blockRest
        ? Boundary(kind, done, next, _clock())
        : null;
    if (boundary != null) {
      _crossBoundary(boundary, seconds);
      return;
    }
    if (seconds <= 0) {
      _complete(Phase(kind, next, 0, _clock()));
      return;
    }
    _begin(kind, next, seconds);
    onCue(
      kind == PhaseKind.switchSides ? Cue.switchSides : Cue.rest,
      kind == PhaseKind.switchSides
          ? 'Switch sides'
          : 'Rest $seconds seconds. Next, ${next.exercise.exerciseName}',
    );
  }

  /// A round or block is over: always marked with its own cue. With a rest,
  /// the rest says so; with none, a brief banner does, and the boundary cue
  /// stands in for the next exercise's "go".
  void _crossBoundary(Boundary b, int seconds) {
    final cue = b.isBlock ? Cue.blockEnd : Cue.roundEnd;
    final next = b.next;
    final coming = b.isBlock
        ? 'Next, ${next.block.name}'
        : '${b.roundWord} ${next.round} of ${next.block.rounds} next';
    if (seconds > 0) {
      _begin(b.kind, next, seconds, boundary: b);
      onCue(cue, '${b.doneLabel}. Rest $seconds seconds. $coming');
      return;
    }
    _banner = b;
    onCue(cue, '${b.doneLabel}. $coming. ${_name(next)}');
    if (isHold(next)) {
      // No rest to count down, so give the hold its get-ready.
      final leadIn = next.exercise.leadInS;
      if (leadIn > 0) {
        _begin(PhaseKind.getReady, next, leadIn);
      } else {
        _beginHold(next, cue: false);
      }
    } else {
      notifyListeners();
    }
  }

  static String _name(WorkoutStep step) => switch (step.side) {
    'left' => '${step.exercise.exerciseName}, left side',
    'right' => '${step.exercise.exerciseName}, right side',
    _ => step.exercise.exerciseName,
  };
}
