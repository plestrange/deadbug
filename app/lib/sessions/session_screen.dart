import 'dart:async';
import 'dart:math' show max, pi;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart'
    show EntryDraft, convertWeight, formatLift, showLift;
import '../auth/auth.dart' show authChanges, signedIn;
import '../bands/band_widgets.dart';
import '../bands/bands.dart';
import '../bands/resistance_widgets.dart';
import '../editor/entry_dialog.dart';
import '../editor/pickers.dart';
import '../history/history.dart'
    show History, historyProvider, savedHistoryProvider;
import '../models/exercise.dart' show sidesLabel;
import '../models/resistance.dart';
import '../plan/plan.dart';
import '../plan/plan_providers.dart';
import '../screens/workout_screen.dart' show startWorkout;
import '../theme.dart';
import '../timer/cue_player.dart';
import '../timer/keep_alive.dart';
import '../timer/workout_timer.dart';
import 'flow.dart';
import 'number_row.dart';
import 'session.dart';
import 'session_repository.dart';
import '../weights/plate_line.dart';
import '../weights/weights.dart';
import '../weights/bodyweight.dart';
import '../models/hold.dart';
import '../text_limits.dart';

part 'step_view.dart';
part 'step_progress.dart';
part 'rest_panels.dart';
part 'session_end.dart';

/// The guided workout screen: one step at a time, with a big Done button.
class SessionScreen extends ConsumerStatefulWidget {
  const SessionScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends ConsumerState<SessionScreen> {
  Session? _session;
  String? _error;

  /// The values Done will log for the current step.
  Values? _values;
  WorkoutStep? _valuesFor;

  /// What's been logged or skipped on this screen, oldest first: how to
  /// describe each, and how to take it back. Undo works back through them.
  final _undos = <(String, void Function(Session))>[];

  WorkoutTimer? _timer;
  Timer? _ticker;
  final _cues = CuePlayer();
  String? _notified;
  StreamSubscription<String>? _replaced;

  SessionRepository get _repo => ref.read(sessionRepositoryProvider);

  @override
  void initState() {
    super.initState();
    // Upright for the whole workout, however the phone is put down.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _initCues();
    _load();
    _replaced = _repo.replaced.listen((id) {
      if (id == widget.id) _takeServerCopy();
    });
  }

  /// Carried on, finished or deleted on another device: show the server's
  /// copy, or leave if it's no longer unfinished.
  Future<void> _takeServerCopy() async {
    final session = await _repo.session(widget.id);
    if (!mounted || _session == null) return;
    _ticker?.cancel();
    _ticker = null;
    _timer?.dispose();
    _timer = null;
    _undos.clear();
    _values = null;
    _valuesFor = null;
    final messenger = ScaffoldMessenger.of(context);
    if (session == null || !session.isUnfinished) {
      unawaited(letGo());
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            session == null
                ? 'This workout was deleted on another device.'
                : 'This workout was finished on another device.',
          ),
        ),
      );
      context.go(session == null ? '/workouts' : _backTo());
      return;
    }
    setState(() => _session = session);
    _startTimer(session);
    // If changes here were dropped, the app says so (and which) instead.
    if (_repo.lastDropped(widget.id) == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Picked up where another device left off.'),
        ),
      );
    }
  }

  Future<void> _initCues() async {
    await _cues.init();
    if (mounted) setState(() {}); // show the saved sound settings
    if (_cues.problem != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Timer sounds unavailable: ${_cues.problem}')),
      );
    }
  }

  /// Change a sound setting: it takes effect at once and is saved behind.
  /// (setState mustn't be given the save's Future.)
  void _changeCues(Future<void> Function() change) {
    unawaited(change());
    setState(() {});
  }

  @override
  void dispose() {
    _replaced?.cancel();
    _ticker?.cancel();
    _timer?.dispose();
    _cues.dispose();
    letGo();
    keepScreenOn(false);
    SystemChrome.setPreferredOrientations([]); // the rest of the app rotates
    super.dispose();
  }

  void _startTimer(Session session) {
    final timer = WorkoutTimer(
      session,
      valuesFor: _currentValues, // a weight or band changed before the hold
      onLogged: (log) {
        // A hold finished by itself: save it, and offer Undo.
        final step = session.steps.firstWhere(
          (s) => s.exercise.sets.contains(log),
        );
        _undos.add((_describe(step, log), (s) => s.undo(log)));
        _valuesFor = null;
        _change((_) {});
      },
      onCue: (cue, words) {
        _cues.buzz(cue);
        _cues.play(cue, words);
      },
    )..addListener(_onTimer);
    _timer = timer;
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => timer.tick(),
    );
    _onTimer();
  }

  /// Redraw, and keep the ongoing notification up to date.
  void _onTimer() {
    if (!mounted) return;
    setState(() {});
    // On while anything counts down: a hold, its get-ready, a rest.
    keepScreenOn(_timer?.phase != null && !_timer!.isPaused);
    final session = _session!;
    if (!session.isRunning) return;
    final phase = _timer?.phase;
    final next = session.current;
    final text = phase != null
        ? '${_phaseLabel(phase.kind)} ${_clock(_timer!.remaining)}'
              '${_timer!.isPaused ? ' (paused)' : ''}'
              ' · ${phase.step.exercise.exerciseName}'
        : next == null
        ? 'All done'
        : 'Up next: ${next.exercise.exerciseName}';
    if (text != _notified) {
      _notified = text;
      keepAlive(session.name, text);
    }
  }

  Future<void> _load() async {
    final session = await _repo.session(widget.id);
    if (session == null) {
      setState(() => _error = 'This workout isn\'t on this phone.');
      return;
    }
    if (session.status == 'paused') await _repo.resume(session);
    setState(() => _session = session);
    _startTimer(session);
  }

  /// Save every change locally right away; it uploads when there's signal.
  Future<void> _change(void Function(Session s) change) async {
    final session = _session!;
    setState(() => change(session));
    session.renumber();
    await _repo.save(session);
    ref.invalidate(unfinishedSessionsProvider);
  }

  Values _currentValues(WorkoutStep step) {
    if (_valuesFor == null || !_valuesFor!.sameAs(step)) {
      _values = _startingValues(
        _session!,
        step.exercise,
        ref.read(knownBandsProvider),
      );
      _valuesFor = step;
    }
    // The first time, with no band in the workout: the lightest, once the
    // bands have loaded.
    final values = _values!;
    final e = step.exercise;
    if (e.tracksBand && e.bandKindId == null) {
      // A built-in exercise has no set of its own: last time's.
      e.bandKindId = ref.read(knownBandsProvider).kindOf(e.last?.bandId)?.id;
    }
    if (step.exercise.tracksBand && values.bandId == null) {
      values.bandId = ref
          .read(knownBandsProvider)
          .lightest(step.exercise.bandKindId)
          ?.id;
    }
    return values;
  }

  /// What [e] needs, e.g. "10 reps · 35 lb": for the exercise on screen,
  /// with any change not logged yet.
  String _targetOf(SessionExercise e) {
    final current = _session!.current;
    final bands = ref.read(knownBandsProvider);
    return _targetLine(
      e,
      current != null && identical(current.exercise, e)
          ? _currentValues(current)
          : _startingValues(_session!, e, bands),
      bands,
    );
  }

  /// Hold [e] for [seconds] from the next set on, today only. Its timer
  /// needs at least a second.
  Future<void> _setHoldTime(SessionExercise e, int seconds) => _change((_) {
    e.targetDurationS = max(1, seconds);
    // Already worked out for the set on screen; a weight or band changed
    // there stays.
    if (_valuesFor?.exercise.id == e.id) {
      _values?.durationS = e.targetDurationS;
    }
  });

  /// Do [e] with something else for the rest of this workout.
  Future<void> _switchTo(SessionExercise e, String resistance) async {
    String? kind;
    if (resistance == 'band') {
      kind = await bandKindFor(
        context,
        ref.read(knownBandsProvider),
        kindId: e.bandKindId,
        lastBandId: e.lasts['band']?.bandId,
      );
      if (kind == null || !mounted) return;
    }
    _valuesFor = null;
    await _change((_) => e.switchTo(resistance, bandKindId: kind));
  }

  Future<void> _done(WorkoutStep step) async {
    final values = _currentValues(step);
    final logged = <SetLog>[];
    await _change((s) => logged.addAll(s.log(step, values)));
    _valuesFor = null;
    // A second tap, or a hold's timer finishing the step at the same moment:
    // it's already logged, so there's nothing to add or undo.
    if (logged.isEmpty) return;
    setState(
      () => _undos.add((
        _describe(step, logged.first, bothSides: logged.length > 1),
        (s) {
          for (final log in logged.reversed) {
            s.undo(log);
          }
        },
      )),
    );
    HapticFeedback.mediumImpact();
    _timer?.stepLogged(step);
  }

  /// Take back the last log or skip; Undo then offers the one before. Shown
  /// on screen rather than in a snackbar, which would cover the Done button.
  Future<void> _undo() async {
    final (_, revert) = _undos.removeLast();
    _valuesFor = null;
    _timer?.cancel();
    await _change(revert);
  }

  /// Skip the exercise on screen, and offer Undo, which puts you back on
  /// the same step.
  Future<void> _skip(SessionExercise e) async {
    final status = e.status;
    final (id, round, side) = (
      _session!.resumeSessionExerciseId,
      _session!.resumeRound,
      _session!.resumeSide,
    );
    _valuesFor = null;
    _timer?.cancel();
    _undos.add((
      'skip · ${e.exerciseName}',
      (s) {
        e.status = status;
        s
          ..resumeSessionExerciseId = id
          ..resumeRound = round
          ..resumeSide = side;
      },
    ));
    await _change((s) => s.skip(e));
  }

  String _describe(WorkoutStep step, SetLog log, {bool bothSides = false}) => [
    step.exercise.exerciseName +
        (bothSides ? ' (each side)' : _sideText(log.side)),
    if (log.reps != null) '${log.reps} reps',
    if (log.durationS case final s?) holdDone(s, withReps: log.reps != null),
    ?loadLabel(
      log.resistance,
      weight: log.weight == null
          ? null
          : formatLift(log.resistance, log.weight!, log.weightUnit!),
      band: log.bandId == null
          ? null
          : ref.read(knownBandsProvider).fullLabel(log.bandId),
    ),
  ].join(' · ');

  Future<void> _swap(SessionExercise original) async {
    final picked = await pickExercise(
      context,
      title: 'Swap ${original.exerciseName} for…',
      note: 'Today only. ${_session!.name} stays the same.',
      insteadOf: original.exerciseId,
    );
    if (picked == null) return;
    _timer?.cancel();
    await _change((s) => s.swapFor(original, picked));
    _valuesFor = null;
  }

  /// Add an exercise that wasn't planned to the end of [block], asking for
  /// its target first. Today only, like Swap.
  Future<void> _add(SessionBlock block) async {
    final session = _session!;
    final picked = await pickExercise(
      context,
      title: 'Add to ${block.name}',
      note: 'Today only. ${session.name} stays the same.',
    );
    if (picked == null || !mounted) return;
    final entry = EntryDraft(
      exerciseId: picked.id,
      exerciseName: picked.name,
      sides: picked.defaultSides,
      tracksReps: picked.tracksReps,
      tracksDuration: picked.tracksDuration,
      tracksWeight: picked.tracksWeight,
      targetWeightUnit: session.defaultWeightUnit,
      tracksBand: picked.startsWithBand,
      bandKindId: picked.bandKindId,
      resistance: picked.defaultResistance,
      resistances: picked.resistances,
    );
    if (!await editEntry(context, entry, needsHoldTime: true)) return;
    final notes = entry.notes?.trim() ?? '';
    await _change(
      (s) => s.addExercise(
        block,
        exerciseId: entry.exerciseId,
        exerciseName: entry.exerciseName,
        tracksReps: entry.tracksReps,
        tracksDuration: entry.tracksDuration,
        tracksWeight: entry.tracksWeight,
        sides: entry.sides,
        targetReps: entry.targetReps,
        targetRepsMax: entry.targetRepsMax,
        targetDurationS: entry.targetDurationS,
        targetWeight: entry.targetWeight,
        targetWeightUnit: entry.targetWeightUnit,
        bandKindId: entry.tracksBand || entry.resistances.isNotEmpty
            ? entry.bandKindId
            : null,
        targetBandId: entry.targetBandId,
        resistance: entry.resistance,
        resistances: entry.resistances,
        lasts: picked.lasts,
        notes: notes.isEmpty ? null : notes,
        duringWorkout: true,
      ),
    );
  }

  Future<void> _pause() async {
    _timer?.cancel();
    unawaited(letGo()); // don't hold up leaving the screen
    await _change((s) => s.pause());
    if (mounted) context.go(_backTo());
  }

  /// The Plan tab if this workout is on today's plan, else Workouts.
  String _backTo() {
    final schedule = ref.read(scheduleProvider).value;
    final today = ref.read(todayProvider);
    return schedule != null && plannedOn(schedule, today, _session!.workoutId)
        ? '/plan'
        : '/workouts';
  }

  /// Offer the next workout planned today, if there is one. Returns true if
  /// it was started.
  Future<bool> _offerNext() async {
    final schedule = ref.read(scheduleProvider).value;
    if (schedule == null) return false;
    final today = ref.read(todayProvider);
    final history =
        ref.read(historyProvider).value ??
        await ref.refresh(savedHistoryProvider.future) ??
        History(const []);
    final next = nextWorkoutToday(
      schedule,
      history,
      today: today,
      justDone: _session!.workoutId,
    );
    if (next == null || !mounted) return false;
    final start = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Next: ${next.name}'),
        content: Text('${next.name} is also on today\'s plan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Later'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start'),
          ),
        ],
      ),
    );
    if (start != true || !mounted) return false;
    return startWorkout(context, ref, next.id);
  }

  Future<void> _finish() async {
    final session = _session!;
    String? reason;
    if (!session.allDone) {
      final answer = await showDialog<_EndEarly>(
        context: context,
        builder: (context) => const _EndEarlyDialog(),
      );
      if (answer == null) return; // keep going
      reason = answer.note;
    }
    _timer?.cancel();
    unawaited(letGo()); // don't hold up leaving the screen
    await _change((s) {
      // Added to any note already written, rather than replacing it.
      if (reason != null) s.notes = fitText([?s.notes, reason].join('\n'));
      s.finish();
    });
    ref.invalidate(historyProvider); // it updates again once uploaded
    if (!mounted) return;
    final back = _backTo();
    if (await _offerNext()) return;
    if (mounted) context.go(back);
  }

  void _openOverview() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _Overview(
      session: _session!,
      targetOf: _targetOf,
      onJump: (e) {
        Navigator.pop(context);
        _valuesFor = null;
        _timer?.cancel();
        _change((s) => s.jumpTo(e));
      },
      onSkip: (e) {
        _timer?.cancel();
        return _change((s) => s.skip(e));
      },
      onUnskip: (e) {
        // Straight to its first missed set.
        Navigator.pop(context);
        _valuesFor = null;
        _timer?.cancel();
        return _change((s) => s.unskip(e));
      },
      onSwap: (e) {
        Navigator.pop(context);
        _swap(e);
      },
      onMove: (e, delta) => _change((s) => s.move(e, delta)),
      onAdd: (block) {
        Navigator.pop(context);
        _add(block);
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final session = _session;
    // No timer for a moment while leaving a workout finished elsewhere.
    if (session == null || _timer == null) {
      return Scaffold(
        appBar: AppBar(),
        body: SignedOutNotice(
          child: Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Text(_error!),
          ),
        ),
      );
    }
    final step = session.current;
    final timer = _timer!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final phases = theme.extension<PhaseColors>() ?? PhaseColors.light;
    // Dark full-screen colour while working (get ready, hold); null = light.
    final screen = step == null
        ? null
        : phases.screenFor(timer.phase?.kind, timerPaused: timer.isPaused);
    final fg = screen == null ? scheme.onSurface : phases.onPhase;
    return Scaffold(
      backgroundColor: screen ?? scheme.surface,
      appBar: AppBar(
        backgroundColor: screen ?? scheme.surface,
        foregroundColor: fg,
        titleTextStyle: theme.textTheme.titleLarge?.copyWith(color: fg),
        title: Text(session.name),
        actions: [
          // Ending early; once everything's done, Finish workout takes over.
          if (step != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              // Red, and outlined so it reads as a button. On a coloured
              // screen, solid red: red text wouldn't show on it.
              child: screen == null
                  ? OutlinedButton(
                      onPressed: _finish,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                        foregroundColor: scheme.error,
                        side: BorderSide(color: scheme.error),
                      ),
                      child: const Text('End'),
                    )
                  : FilledButton(
                      onPressed: _finish,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 40),
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      child: const Text('End'),
                    ),
            ),
          IconButton(
            tooltip: _cues.muted ? 'Turn sounds on' : 'Mute sounds',
            icon: Icon(_cues.muted ? Icons.volume_off : Icons.volume_up),
            onPressed: () => _changeCues(() => _cues.setMuted(!_cues.muted)),
          ),
          IconButton(
            tooltip: 'Overview',
            icon: const Icon(Icons.format_list_bulleted),
            onPressed: _openOverview,
          ),
          PopupMenuButton<String>(
            onSelected: (choice) => switch (choice) {
              'spoken' => _changeCues(() => _cues.setSpoken(!_cues.spoken)),
              'test' => _cues.play(Cue.go, 'Sound check', evenIfMuted: true),
              _ => _pause(),
            },
            itemBuilder: (context) => [
              CheckedPopupMenuItem(
                value: 'spoken',
                checked: _cues.spoken,
                child: const Text('Spoken cues'),
              ),
              const PopupMenuItem(value: 'test', child: Text('Test sound')),
              const PopupMenuItem(
                value: 'pause',
                child: Text('Pause for later'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: SignedOutNotice(
          child: step == null
              ? _AllDone(
                  session: session,
                  onFinish: _finish,
                  lastLogged: _undos.lastOrNull?.$1,
                  onUndo: _undo,
                )
              : _StepView(
                  session: session,
                  targetOf: _targetOf,
                  step: step,
                  timer: timer,
                  values: _currentValues(step),
                  bands: ref.watch(knownBandsProvider),
                  screen: screen,
                  phases: phases,
                  onChanged: () => setState(() {}),
                  onHoldTime: (s) => _setHoldTime(step.exercise, s),
                  onDone: () => _done(step),
                  onSkip: () => _skip(step.exercise),
                  onSwap: () => _swap(step.exercise),
                  onResistance: (r) => _switchTo(step.exercise, r),
                  onPauseForLater: _pause,
                  lastLogged: _undos.lastOrNull?.$1,
                  onUndo: _undo,
                ),
        ),
      ),
    );
  }
}

/// Above the workout while signed out (see signInRedirect): it carries on,
/// and uploads once you sign in again.
class SignedOutNotice extends StatelessWidget {
  const SignedOutNotice({
    super.key,
    required this.child,
    @visibleForTesting this.isSignedIn = _signedInNow,
  });

  final Widget child;
  final bool Function() isSignedIn;

  static bool _signedInNow() => signedIn;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: authChanges,
    builder: (context, _) => isSignedIn()
        ? child
        : Column(
            children: [
              Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: const ListTile(
                  leading: Icon(Icons.cloud_off_outlined),
                  title: Text(
                    'You\'ve been signed out. Carry on: this workout is kept '
                    'on this device and uploads once you sign in again.',
                  ),
                ),
              ),
              Expanded(child: child),
            ],
          ),
  );
}

/// The values [e]'s next set starts at: [SessionFlow.prefillFor], ready to
/// show. A target or last time in the other unit is put in yours, to the
/// nearest half (16 kg is 35.5 lb), and with no band yet, it's the lightest.
Values _startingValues(Session session, SessionExercise e, Bands bands) {
  final values = session.prefillFor(e);
  final unit = session.defaultWeightUnit;
  if (values.weight != null &&
      values.weightUnit != null &&
      values.weightUnit != unit) {
    values.weight =
        (convertWeight(values.weight!, values.weightUnit!, unit) * 2).round() /
        2;
    values.weightUnit = unit;
  }
  if (e.tracksBand) {
    // A built-in exercise has no set of its own: last time's.
    final kind = e.bandKindId ?? bands.kindOf(e.last?.bandId)?.id;
    values.bandId ??= bands.lightest(kind)?.id;
  }
  return values;
}

String _clock(Duration d) {
  final seconds = (d.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
