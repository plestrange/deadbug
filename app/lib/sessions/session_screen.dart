import 'dart:async';
import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart'
    show EntryDraft, convertWeight, formatLift, showLift;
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
      final values = _session!.prefill(step);
      // A target or last time in the other unit starts in yours, to the
      // nearest half: 16 kg is 35.5 lb.
      final unit = _session!.defaultWeightUnit;
      if (values.weight != null &&
          values.weightUnit != null &&
          values.weightUnit != unit) {
        values.weight =
            (convertWeight(values.weight!, values.weightUnit!, unit) * 2)
                .round() /
            2;
        values.weightUnit = unit;
      }
      _values = values;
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
    await _change(
      (s) => s.swap(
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
      ),
    );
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
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Text(_error!),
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
        child: step == null
            ? _AllDone(
                session: session,
                onFinish: _finish,
                lastLogged: _undos.lastOrNull?.$1,
                onUndo: _undo,
              )
            : _StepView(
                session: session,
                step: step,
                timer: timer,
                values: _currentValues(step),
                bands: ref.watch(knownBandsProvider),
                screen: screen,
                phases: phases,
                onChanged: () => setState(() {}),
                onDone: () => _done(step),
                onSkip: () => _skip(step.exercise),
                onSwap: () => _swap(step.exercise),
                onResistance: (r) => _switchTo(step.exercise, r),
                onPauseForLater: _pause,
                lastLogged: _undos.lastOrNull?.$1,
                onUndo: _undo,
              ),
      ),
    );
  }
}

/// The answer from [_EndEarlyDialog]: end now, with this note if any.
class _EndEarly {
  const _EndEarly(this.note);

  final String? note;
}

/// Confirms ending a workout early, and optionally says why: tap a typical
/// reason, add some detail, both, or neither.
class _EndEarlyDialog extends StatefulWidget {
  const _EndEarlyDialog();

  static const reasons = ['Out of time', 'Tired or unwell', 'Pain or injury'];

  @override
  State<_EndEarlyDialog> createState() => _EndEarlyDialogState();
}

class _EndEarlyDialogState extends State<_EndEarlyDialog> {
  final _detail = TextEditingController();
  String? _reason;

  @override
  void dispose() {
    _detail.dispose();
    super.dispose();
  }

  /// "Pain or injury: left hip", either part alone, or null for neither.
  String? get _note {
    final detail = _detail.text.trim();
    final parts = [?_reason, if (detail.isNotEmpty) detail];
    return parts.isEmpty ? null : parts.join(': ');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true, // room for the keyboard
      title: const Text('End the workout now?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Anything not done yet is left as not done. You can\'t add '
            'to this workout afterwards.',
          ),
          const SizedBox(height: 16),
          Text(
            'Why? (optional)',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final reason in _EndEarlyDialog.reasons)
                ChoiceChip(
                  label: Text(reason),
                  selected: _reason == reason,
                  onSelected: (on) =>
                      setState(() => _reason = on ? reason : null),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            inputFormatters: textLimit,
            controller: _detail,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Add detail'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep going'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _EndEarly(_note)),
          child: const Text('End workout'),
        ),
      ],
    );
  }
}

String _sideText(String? side) => switch (side) {
  'left' => ' (left)',
  'right' => ' (right)',
  _ => '',
};

/// "Target 10–12 · last time 12", or null when there's neither.
String? _hint(String? target, String? last) {
  final parts = [
    if (target != null) 'Target $target',
    if (last != null) 'last time $last',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// One step: what to do, the numbers to log, and the big button.
///
/// While you work (getting ready, holding) the whole screen takes a dark
/// phase colour, readable from across the room; pauses (rest, switching
/// sides) and rep exercises use the normal light screen.
class _StepView extends StatelessWidget {
  const _StepView({
    required this.session,
    required this.step,
    required this.timer,
    required this.values,
    required this.bands,
    required this.screen,
    required this.phases,
    required this.onChanged,
    required this.onDone,
    required this.onSkip,
    required this.onSwap,
    required this.onResistance,
    required this.onPauseForLater,
    required this.onUndo,
    this.lastLogged,
  });

  final Session session;
  final WorkoutStep step;
  final WorkoutTimer timer;
  final Values values;
  final Bands bands;

  /// The full-screen phase colour, or null for the light screen.
  final Color? screen;
  final PhaseColors phases;
  final VoidCallback onChanged;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final VoidCallback onSwap;
  final ValueChanged<String> onResistance;
  final VoidCallback onPauseForLater;
  final VoidCallback onUndo;

  /// e.g. "Clamshell (left) · 12 reps", while it can still be undone.
  final String? lastLogged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dark = screen != null;
    final fg = dark ? phases.onPhase : scheme.onSurface;
    final fgMuted = dark ? phases.onPhase : scheme.onSurfaceVariant;
    final e = step.exercise;
    final all = session.steps;
    final done = all.where((s) => s.isDone).length;
    final phase = timer.phase;
    final hold = isHold(step);
    // One Done logs every side of a rep exercise; a hold does one at a time.
    final bothSides = !hold && step.sidesLeft.length > 1;
    // During a pause, this step is the one coming up.
    final upNext = phase != null && phase.isPause;
    // Before a new block: the whole block, not just its first exercise.
    final blockRest = phase?.kind == PhaseKind.blockRest;
    // Getting ready for, switching sides in, or doing, a hold.
    final working = phase != null && !phase.isPause;
    final timerPaused = timer.isPaused;
    // A running hold needs no numbers: the timer logs it.
    final showNumbers = !(hold && phase != null && !upNext);
    final (
      String label,
      IconData icon,
      VoidCallback action,
    ) = switch (phase?.kind) {
      _ when working && timerPaused => (
        'Resume',
        Icons.play_arrow_rounded,
        timer.resume,
      ),
      null when hold => ('Start', Icons.play_arrow_rounded, timer.startHold),
      null => ('Done', Icons.check_rounded, onDone),
      PhaseKind.getReady => (
        'Start now',
        Icons.play_arrow_rounded,
        timer.finishNow,
      ),
      PhaseKind.hold => ('Done', Icons.check_rounded, timer.finishNow),
      PhaseKind.switchSides => (
        step.side == null ? 'Start now' : 'Start ${step.side} side',
        Icons.play_arrow_rounded,
        timer.finishNow,
      ),
      _ => ('Skip rest', Icons.skip_next_rounded, timer.finishNow),
    };
    final roundWord = step.block.flow == 'circuit' ? 'Round' : 'Set';
    // Skip rest looks like the Rest card, not like Done, so a quick second
    // tap on Done doesn't cut the rest short unnoticed.
    final skipRest = switch (phase?.kind) {
      PhaseKind.rest || PhaseKind.roundRest || PhaseKind.blockRest => true,
      _ => false,
    };
    final light = Theme.of(context).brightness == Brightness.light;
    final skipRestText = light ? DeadBugColors.accentText : scheme.onSurface;

    // What comes after a running hold, e.g. "Then: switch sides · 5 s".
    String? then;
    if (phase?.kind == PhaseKind.hold && !timerPaused) {
      // After the left side of a hold comes the right.
      final next = step.sidesLeft.length > 1 ? step : session.nextAfter(step);
      if (next != null) {
        final (kind, seconds) = pauseBetween(step, next);
        if (seconds > 0) {
          then =
              'Then: ${kind == PhaseKind.switchSides ? 'switch sides' : 'rest'}'
              ' · $seconds s';
        }
      }
    }

    final outlined = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 52),
      foregroundColor: fg,
      backgroundColor: dark
          ? Colors.transparent
          : scheme.surfaceContainerLowest,
      side: BorderSide(
        color: dark
            ? phases.onPhase.withValues(alpha: 0.6)
            : scheme.outlineVariant,
        width: dark ? 1.5 : 1,
      ),
    );

    final banner = timer.banner;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BlockProgress(
            steps: all,
            current: step.block,
            checkColor: screen ?? scheme.onPrimary,
            color: dark ? phases.onPhase : scheme.primary,
            backgroundColor: dark
                ? phases.onPhase.withValues(alpha: 0.25)
                : scheme.outlineVariant,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${step.block.name} · $roundWord ${step.round} of '
                  '${step.block.rounds}',
                  style: text.labelLarge?.copyWith(color: fgMuted),
                ),
              ),
              Text(
                '$done of ${all.length}',
                style: text.labelLarge?.copyWith(color: fgMuted),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: banner == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _BoundaryBanner(banner),
                        ),
                ),
                if (upNext)
                  _PausePanel(
                    timer: timer,
                    phase: phase,
                    color: phases.restPanel,
                  ),
                if (blockRest) ...[
                  const SizedBox(height: 22),
                  _NextBlock(
                    block: step.block,
                    // This round's exercises, as they'll come.
                    exercises: {
                      for (final s in all)
                        if (identical(s.block, step.block) &&
                            s.round == step.round)
                          s.exercise,
                    }.toList(),
                    upNext: e,
                  ),
                ],
                if (upNext && !blockRest) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Up next',
                    style: text.labelLarge?.copyWith(
                      color: DeadBugColors.accentText,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (working)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      switch (phase.kind) {
                        PhaseKind.getReady when timerPaused =>
                          'Paused · Get ready',
                        PhaseKind.getReady => 'Get ready',
                        PhaseKind.switchSides when timerPaused =>
                          'Paused · Switch sides',
                        PhaseKind.switchSides => 'Switch sides',
                        _ when timerPaused => 'Paused · Hold',
                        _ => 'Hold',
                      },
                      style: text.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                if (!blockRest) ...[
                  Text(
                    e.exerciseName,
                    style: (upNext ? text.headlineLarge : text.displaySmall)
                        ?.copyWith(color: fg),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (step.side != null || e.sides == 'alternating')
                        _Pill(
                          switch (step.side) {
                            _ when bothSides => 'Each side',
                            'left' => 'Left side',
                            'right' => 'Right side',
                            _ => sidesLabel(e.sides),
                          },
                          dark: dark,
                          strong: true,
                        ),
                      if (hold)
                        _Pill('${e.targetDurationS} s hold', dark: dark),
                    ],
                  ),
                  if (e.notes != null && !working)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.sticky_note_2_outlined,
                            size: 20,
                            color: fgMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              e.notes!,
                              style: text.bodyLarge?.copyWith(color: fg),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (working && phase.kind == PhaseKind.hold) ...[
                    const SizedBox(height: 20),
                    Center(
                      child: _HoldRing(timer: timer, phase: phase, color: fg),
                    ),
                    if (then != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(
                          then,
                          textAlign: TextAlign.center,
                          style: text.titleSmall?.copyWith(color: fg),
                        ),
                      ),
                  ],
                  if (working && phase.isLeadIn)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        children: [
                          Text(
                            '${(timer.remaining.inMilliseconds / 1000).ceil()}',
                            style: text.displayLarge?.copyWith(
                              fontSize: 200,
                              height: 1,
                              color: fg,
                            ),
                          ),
                          Text(
                            'Get into position',
                            style: text.titleMedium?.copyWith(color: fg),
                          ),
                        ],
                      ),
                    ),
                  if (phase == null && hold)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        'Start counts you in.',
                        style: text.titleMedium?.copyWith(color: fgMuted),
                      ),
                    ),
                  const SizedBox(height: 20),
                  if (showNumbers && e.resistances.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ResistanceChips(
                        key: ValueKey(e.id),
                        offered: e.resistances,
                        selected: e.resistance,
                        usual: {e.plannedResistance, ...e.lasts.keys},
                        onSelected: onResistance,
                      ),
                    ),
                  if (showNumbers && !hold && e.tracksReps)
                    NumberCard(
                      label: 'Reps',
                      hint: _hint(
                        e.targetReps == null
                            ? null
                            : e.targetRepsMax != null
                            ? '${e.targetReps}–${e.targetRepsMax}'
                            : '${e.targetReps}',
                        e.last?.reps?.toString(),
                      ),
                      value: values.reps?.toDouble(),
                      step: 1,
                      format: (v) => '${v.toInt()}',
                      onChanged: (v) {
                        values.reps = v?.toInt();
                        onChanged();
                      },
                    ),
                  if (showNumbers && !hold && e.tracksDuration)
                    NumberCard(
                      label: holdField(withReps: e.tracksReps),
                      hint: _hint(
                        e.targetDurationS == null
                            ? null
                            : '${e.targetDurationS} s',
                        e.last?.durationS == null
                            ? null
                            : '${e.last!.durationS} s',
                      ),
                      value: values.durationS?.toDouble(),
                      step: 5,
                      // Like the weight: −5/+5, with −1/+1 inside.
                      smallStep: 1,
                      format: (v) => '${v.toInt()}',
                      onChanged: (v) {
                        values.durationS = v?.toInt();
                        onChanged();
                      },
                    ),
                  if (showNumbers && e.tracksWeight)
                    Consumer(
                      builder: (context, ref, _) {
                        final equipment = ref.watch(
                          equipmentProvider(e.exerciseId),
                        );
                        final plain = e.resistance == null;
                        final pounds = values.weightUnit != 'kg';
                        final steps =
                            (ref.watch(weightSettingsProvider).value ??
                                    const WeightSettings())
                                .dumbbellSteps(values.weight ?? 0);
                        // Yours may say more, e.g. "barbell, bench".
                        final dumbbell =
                            pounds &&
                            (e.resistance == 'dumbbell' ||
                                plain &&
                                    (equipment?.contains('dumbbell') ?? false));
                        final barbell =
                            pounds &&
                            plain &&
                            (equipment?.contains('barbell') ?? false);
                        final loaded = e.resistance == loadedBodyweight;
                        // Plain bodyweight, from before it could be added to, is none added.
                        final lastWeight = e.last == null
                            ? null
                            : e.last!.weight ?? (loaded ? 0.0 : null);
                        return NumberCard(
                          label: 'Weight',
                          hint: lastWeight == null
                              ? null
                              : 'Last ${showLift(e.resistance, lastWeight, e.last!.weightUnit ?? session.defaultWeightUnit, session.defaultWeightUnit)}',
                          unit: loaded && values.weight == 0
                              ? null
                              : values.weightUnit,
                          lowest: loaded ? null : 0,
                          stepFormat: plainNumber,
                          onType: loaded
                              ? () => typeBodyweight(
                                  context,
                                  value: values.weight ?? 0,
                                  onChanged: (v) {
                                    values.weight = v;
                                    onChanged();
                                  },
                                )
                              : null,
                          value: values.weight,
                          step: dumbbell
                              ? steps.up
                              : pounds
                              ? 5
                              : 2.5,
                          lowerStep: dumbbell ? steps.down : null,
                          footer: barbell && values.weight != null
                              ? PlateLine(
                                  exerciseId: e.exerciseId,
                                  weight: values.weight!,
                                  lifted: [
                                    for (final log
                                        in [...e.sets]..sort(
                                          (a, b) => a.completedAt.compareTo(
                                            b.completedAt,
                                          ),
                                        ))
                                      if (log.weight != null)
                                        convertWeight(
                                          log.weight!,
                                          log.weightUnit ?? 'lb',
                                          'lb',
                                        ),
                                  ],
                                )
                              : null,
                          // Odd kettlebells and dumbbells: 1 lb or kg at a time.
                          smallStep: 1,
                          decimals: true,
                          format: (v) => formatLift(e.resistance, v, '').trim(),
                          onChanged: (v) {
                            values.weight = v;
                            onChanged();
                          },
                          trailing: SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'lb', label: Text('lb')),
                              ButtonSegment(value: 'kg', label: Text('kg')),
                            ],
                            selected: {
                              if (values.weightUnit != null) values.weightUnit!,
                            },
                            emptySelectionAllowed: true,
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onSelectionChanged: (picked) {
                              if (picked.isEmpty) return;
                              values.weightUnit = picked.first;
                              onChanged();
                            },
                          ),
                        );
                      },
                    ),
                  if (showNumbers && e.tracksBand && e.bandKindId == null)
                    OutlinedButton(
                      onPressed: () => onResistance('band'),
                      child: const Text('Choose your bands'),
                    ),
                  if (showNumbers && e.tracksBand && e.bandKindId != null)
                    BandCard(
                      bands: bands,
                      kindId: e.bandKindId!,
                      bandId: values.bandId,
                      hint: _hint(
                        e.targetBandId == null
                            ? null
                            : bands.label(e.targetBandId),
                        e.last?.bandId == null
                            ? null
                            : bands.label(e.last!.bandId),
                      ),
                      onChanged: (id) {
                        values.bandId = id;
                        onChanged();
                      },
                    ),
                ],
              ],
            ),
          ),
          if (lastLogged != null)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onUndo,
                style: OutlinedButton.styleFrom(
                  foregroundColor: fgMuted,
                  // See-through, so it sits on the coloured screens too.
                  backgroundColor: Colors.transparent,
                  side: BorderSide(color: fgMuted.withValues(alpha: 0.5)),
                ),
                icon: const Icon(Icons.undo),
                label: Text(
                  'Undo $lastLogged',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onSkip,
                  style: outlined,
                  icon: const Icon(Icons.skip_next),
                  label: const Text('Skip exercise'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onSwap,
                  style: outlined,
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Swap'),
                ),
              ),
            ],
          ),
          if (working && timerPaused) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onPauseForLater,
              style: outlined,
              icon: const Icon(Icons.schedule),
              label: const Text('Pause for later'),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 84,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (working && !timerPaused) ...[
                  IconButton.outlined(
                    tooltip: 'Pause',
                    onPressed: timer.pause,
                    iconSize: 32,
                    style: IconButton.styleFrom(
                      fixedSize: const Size(84, 84),
                      foregroundColor: fg,
                      side: BorderSide(
                        color: phases.onPhase.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: const Icon(Icons.pause_rounded),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: action,
                    style: FilledButton.styleFrom(
                      backgroundColor: skipRest
                          ? phases.restPanel
                          : dark
                          ? phases.onPhase
                          : scheme.primary,
                      foregroundColor: skipRest
                          ? skipRestText
                          : dark
                          ? DeadBugColors.ink
                          : scheme.onPrimary,
                      iconColor: skipRest
                          ? skipRestText
                          : dark
                          ? screen
                          : scheme.onPrimary,
                      side: skipRest
                          ? BorderSide(color: scheme.primary, width: 2)
                          : null,
                      iconSize: 28,
                      textStyle: text.headlineSmall,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: Icon(icon),
                    label: Text(label),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A round or block ended with no rest: a brief notice above the exercise.
class _BoundaryBanner extends StatelessWidget {
  const _BoundaryBanner(this.boundary);

  final Boundary boundary;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Row(
          children: [
            Icon(
              boundary.isBlock ? Icons.flag_rounded : Icons.replay_rounded,
              color: scheme.onPrimary,
              size: 28,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    boundary.doneLabel,
                    style: text.titleLarge?.copyWith(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    boundary.isBlock
                        ? boundary.nextLabel
                        : '${boundary.roundWord} ${boundary.next.round} of '
                              '${boundary.next.block.rounds}',
                    style: text.titleSmall?.copyWith(color: scheme.onPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The workout's progress, one segment per block, each as wide as its share
/// of the steps. The current block is full strength (its track tinted, so it
/// shows even before anything in it is done), the others muted. When a block
/// is finished its segment swells with a check, then settles.
class _BlockProgress extends StatefulWidget {
  const _BlockProgress({
    required this.steps,
    required this.current,
    required this.color,
    required this.backgroundColor,
    required this.checkColor,
  });

  final List<WorkoutStep> steps;
  final SessionBlock current;
  final Color color;
  final Color backgroundColor;
  final Color checkColor;

  @override
  State<_BlockProgress> createState() => _BlockProgressState();
}

class _BlockProgressState extends State<_BlockProgress>
    with SingleTickerProviderStateMixin {
  static const _height = 14.0;
  static const _swell = 24.0;

  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// Which blocks were finished last time we looked, and which one is
  /// celebrating now.
  Set<SessionBlock> _finished = {};
  SessionBlock? _celebrating;

  // Steps run block by block, so consecutive runs are the blocks.
  List<List<WorkoutStep>> get _segments {
    final segments = <List<WorkoutStep>>[];
    for (final step in widget.steps) {
      if (segments.isEmpty ||
          !identical(segments.last.first.block, step.block)) {
        segments.add([]);
      }
      segments.last.add(step);
    }
    return segments;
  }

  Set<SessionBlock> _finishedNow() => {
    for (final segment in _segments)
      if (segment.every((s) => s.isDone)) segment.first.block,
  };

  @override
  void initState() {
    super.initState();
    _finished = _finishedNow();
  }

  @override
  void didUpdateWidget(_BlockProgress old) {
    super.didUpdateWidget(old);
    // The steps are the session's own, changed in place, so compare against
    // what we saw last time rather than the old widget.
    final now = _finishedNow();
    final newly = now.difference(_finished);
    _finished = now;
    if (newly.isNotEmpty) {
      _celebrating = newly.last;
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final segments = _segments;
    if (segments.isEmpty) segments.add([]);
    final current = widget.current;
    final color = widget.color;
    final tinted = Color.alphaBlend(
      color.withValues(alpha: 0.22),
      widget.backgroundColor,
    );
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        // Up quickly, hold, then back down.
        final t = _pulse.value;
        final swell = !_pulse.isAnimating
            ? 0.0
            : t < 0.2
            ? Curves.easeOut.transform(t / 0.2)
            : t < 0.65
            ? 1.0
            : 1 - Curves.easeIn.transform((t - 0.65) / 0.35);
        return SizedBox(
          height: _height,
          child: Row(
            children: [
              for (final (i, segment) in segments.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  flex: segment.isEmpty ? 1 : segment.length,
                  child: Builder(
                    builder: (context) {
                      final block = segment.firstOrNull?.block;
                      final isCurrent =
                          block != null && identical(block, current);
                      final celebrating =
                          block != null &&
                          identical(block, _celebrating) &&
                          swell > 0;
                      final h = celebrating
                          ? _height + (_swell - _height) * swell
                          : _height;
                      final bar = LinearProgressIndicator(
                        value: segment.isEmpty
                            ? 0
                            : segment.where((s) => s.isDone).length /
                                  segment.length,
                        minHeight: h,
                        borderRadius: BorderRadius.circular(h / 2),
                        color: isCurrent || celebrating
                            ? color
                            : color.withValues(alpha: 0.45),
                        backgroundColor: isCurrent
                            ? tinted
                            : widget.backgroundColor,
                      );
                      if (!celebrating) return bar;
                      // Grows past the row's height without moving anything.
                      return OverflowBox(
                        maxHeight: _swell,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            bar,
                            Opacity(
                              opacity: swell,
                              child: Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: widget.checkColor,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// A rounded label: the side to work, or a hold's length.
class _Pill extends StatelessWidget {
  const _Pill(this.label, {required this.dark, this.strong = false});

  final String label;
  final bool dark;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final (Color bg, Color fg, Color? border) = switch ((dark, strong)) {
      (true, true) => (Colors.white, DeadBugColors.ink, null),
      (true, false) => (
        Colors.transparent,
        Colors.white,
        Colors.white.withValues(alpha: 0.6),
      ),
      (false, true) => (scheme.secondaryContainer, scheme.onSurface, null),
      (false, false) => (
        scheme.surfaceContainerLowest,
        scheme.onSurface,
        scheme.outlineVariant,
      ),
    };
    // A strong pill (which side to work) is big enough to read at a glance.
    return Container(
      height: strong ? 52 : 36,
      padding: EdgeInsets.symmetric(horizontal: strong ? 20 : 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(strong ? 26 : 18),
        border: border == null ? null : Border.all(color: border, width: 1.5),
      ),
      child: Text(
        label,
        style: (strong ? text.headlineSmall : text.titleSmall)?.copyWith(
          color: fg,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// A rest or side switch: one slim row with the countdown and pause, leaving
/// the screen to what's coming. Between rounds or blocks it leads with what
/// you just finished.
class _PausePanel extends StatelessWidget {
  const _PausePanel({
    required this.timer,
    required this.phase,
    required this.color,
  });

  final WorkoutTimer timer;
  final Phase phase;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final left = timer.remaining;
    final b = phase.boundary;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 14),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      b?.doneLabel ?? _phaseLabel(phase.kind),
                      style: text.titleLarge,
                    ),
                    if (b != null)
                      Row(
                        children: [
                          Text(
                            'Rest',
                            style: text.titleSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (!b.isBlock) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: _RoundDots(
                                rounds: b.next.block.rounds,
                                next: b.next.round,
                              ),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
              Text(
                _clock(left),
                style: text.displaySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 12),
              IconButton.filled(
                tooltip: timer.isPaused ? 'Resume' : 'Pause',
                onPressed: timer.isPaused ? timer.resume : timer.pause,
                iconSize: 22,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(44),
                  backgroundColor: scheme.surfaceContainerLowest,
                  foregroundColor: scheme.onSurface,
                ),
                icon: Icon(
                  timer.isPaused
                      ? Icons.play_arrow_rounded
                      : Icons.pause_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: LinearProgressIndicator(
              value: phase.totalS == 0
                  ? 0
                  : 1 - left.inMilliseconds / (phase.totalS * 1000),
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: scheme.surfaceContainerLowest,
            ),
          ),
        ],
      ),
    );
  }
}

/// The deep green labels need the lighter primary to show in dark mode.
Color _labelColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.light
    ? DeadBugColors.accentText
    : Theme.of(context).colorScheme.primary;

/// The block coming up, during the rest before it: each exercise with its
/// target, the first one marked.
class _NextBlock extends ConsumerWidget {
  const _NextBlock({
    required this.block,
    required this.exercises,
    required this.upNext,
  });

  final SessionBlock block;
  final List<SessionExercise> exercises;
  final SessionExercise upNext;

  static String _target(SessionExercise e, Bands bands) => [
    if (e.tracksReps && e.targetReps != null)
      e.targetRepsMax != null
          ? '${e.targetReps}–${e.targetRepsMax} reps'
          : '${e.targetReps} reps',
    if (e.tracksDuration && e.targetDurationS != null)
      holdTarget(e.targetDurationS!, withReps: e.tracksReps),
    if (e.sides != 'both_together') sidesLabel(e.sides).toLowerCase(),
    ?loadLabel(
      e.resistance,
      weight: e.tracksWeight && e.weightTarget != null
          ? formatLift(e.resistance, e.weightTarget!, e.targetWeightUnit ?? '')
          : null,
      band: e.tracksBand && e.targetBandId != null
          ? bands.fullLabel(e.targetBandId)
          : null,
    ),
  ].join(' · ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(knownBandsProvider);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final roundWord = block.flow == 'circuit' ? 'round' : 'set';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Next block',
          style: text.labelLarge?.copyWith(
            color: _labelColor(context),
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 4),
        Text(block.name, style: text.headlineMedium),
        if (block.rounds > 1)
          Text(
            '${block.rounds} ${roundWord}s',
            style: text.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        const SizedBox(height: 12),
        for (final e in exercises)
          _NextBlockRow(
            name: e.exerciseName,
            target: _target(e, bands),
            first: identical(e, upNext),
          ),
      ],
    );
  }
}

class _NextBlockRow extends StatelessWidget {
  const _NextBlockRow({
    required this.name,
    required this.target,
    required this.first,
  });

  final String name;
  final String target;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: first ? scheme.primary : scheme.outlineVariant,
          width: first ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (first)
            Text(
              'Up next',
              style: text.labelMedium?.copyWith(
                color: _labelColor(context),
                fontWeight: FontWeight.w800,
              ),
            ),
          Text(
            name,
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (target.isNotEmpty)
            Text(
              target,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// One dot per round: done, the one coming up (ringed), and still to come.
class _RoundDots extends StatelessWidget {
  const _RoundDots({required this.rounds, required this.next});

  final int rounds;
  final int next;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        for (var r = 1; r <= rounds; r++)
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: r < next ? scheme.primary : scheme.surfaceContainerLowest,
              border: Border.all(
                color: r <= next ? scheme.primary : scheme.outlineVariant,
                width: r == next ? 3 : 1.5,
              ),
            ),
          ),
      ],
    );
  }
}

/// A running hold: a ring that empties as the time runs down.
class _HoldRing extends StatelessWidget {
  const _HoldRing({
    required this.timer,
    required this.phase,
    required this.color,
  });

  final WorkoutTimer timer;
  final Phase phase;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final left = timer.remaining;
    final fraction = phase.totalS == 0
        ? 0.0
        : (left.inMilliseconds / (phase.totalS * 1000)).clamp(0.0, 1.0);
    return Semantics(
      label: '${left.inSeconds} seconds left of ${phase.totalS}',
      child: SizedBox.square(
        dimension: 240,
        child: CustomPaint(
          painter: _RingPainter(fraction, color),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _clock(left),
                  style: text.displayLarge?.copyWith(
                    fontSize: 80,
                    height: 1,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  timer.isPaused
                      ? 'left · timer stopped'
                      : 'of ${_clock(Duration(seconds: phase.totalS))}',
                  style: text.titleSmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.color);

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 14.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      rect,
      0,
      2 * pi,
      false,
      Paint()
        ..color = color.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawArc(
      rect,
      -pi / 2,
      2 * pi * fraction,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color;
}

/// What one exercise came to today, e.g. "L 12 · R 12" or "35 lb × 10",
/// with weights in [unit].
String _recap(SessionExercise e, String unit) {
  if (e.status == 'skipped') return 'Skipped';
  if (e.sets.isEmpty) return 'Not done';
  final sets = [...e.sets]
    ..sort((a, b) => a.completedAt.compareTo(b.completedAt));
  return [
    for (final s in sets)
      '${switch (s.side) {
        'left' => 'L ',
        'right' => 'R ',
        _ => '',
      }}${[if (s.weight != null) showLift(s.resistance, s.weight!, s.weightUnit!, unit), if (s.reps != null) '${s.reps}', if (s.durationS != null) '${s.durationS} s'].join(' × ')}',
  ].join(' · ');
}

class _AllDone extends StatelessWidget {
  const _AllDone({
    required this.session,
    required this.onFinish,
    required this.onUndo,
    this.lastLogged,
  });

  final Session session;
  final VoidCallback onFinish;
  final VoidCallback onUndo;
  final String? lastLogged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final exercises = [
      for (final b in session.blocks)
        for (final e in b.exercises)
          if (e.status != 'swapped_out') e,
    ];
    final exercisesDone = exercises.where((e) => e.status == 'done').length;
    final minutes = DateTime.now().difference(session.startedAt).inMinutes;

    Widget stat(String value, String label) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: text.headlineSmall),
          Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: scheme.secondaryContainer,
                child: Icon(
                  Icons.check_rounded,
                  size: 30,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Text('All done!', style: text.headlineMedium),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  stat('$minutes min', 'Time'),
                  stat('${session.setsLogged}', 'Sets logged'),
                  stat('$exercisesDone of ${exercises.length}', 'Exercises'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  for (final e in exercises)
                    ListTile(
                      dense: true,
                      title: Text(
                        e.exerciseName,
                        style: text.titleSmall?.copyWith(
                          decoration: e.status == 'skipped'
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      subtitle: Text(_recap(e, session.defaultWeightUnit)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            inputFormatters: textLimit,
            initialValue: session.notes,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Add a note, e.g. left hip felt tight',
              prefixIcon: const Icon(Icons.sticky_note_2_outlined),
              filled: true,
              fillColor: scheme.surfaceContainerLowest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
            ),
            // Saved along with the workout when you finish.
            onChanged: (v) =>
                session.notes = v.trim().isEmpty ? null : v.trim(),
          ),
          if (lastLogged != null)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onUndo,
                icon: const Icon(Icons.undo),
                label: Text(
                  'Undo $lastLogged',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 84,
            child: FilledButton(
              onPressed: onFinish,
              style: FilledButton.styleFrom(
                textStyle: text.headlineSmall,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: const Text('Finish workout'),
            ),
          ),
        ],
      ),
    );
  }
}

/// The whole session: what's done, where you are, and today's changes.
class _Overview extends StatefulWidget {
  const _Overview({
    required this.session,
    required this.onJump,
    required this.onSkip,
    required this.onUnskip,
    required this.onSwap,
    required this.onMove,
    required this.onAdd,
  });

  final Session session;
  final ValueChanged<SessionExercise> onJump;
  final Future<void> Function(SessionExercise) onSkip;
  final Future<void> Function(SessionExercise) onUnskip;
  final ValueChanged<SessionExercise> onSwap;
  final Future<void> Function(SessionExercise, int) onMove;
  final ValueChanged<SessionBlock> onAdd;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  Future<void> _then(Future<void> change) async {
    await change;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final current = session.current;
    final steps = session.steps;
    final stepsDone = steps.where((s) => s.isDone).length;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text("Today's workout", style: text.titleLarge),
                ),
                Text(
                  '$stepsDone of ${steps.length} steps',
                  style: text.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'Changes here apply to today only.',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          for (final block in session.blocks) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 16, 4),
              child: Text(
                '${block.name} · ${block.rounds} '
                '${block.flow == 'circuit' ? 'rounds' : 'sets each'}',
                style: text.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final (i, e) in block.exercises.indexed)
              _exerciseTile(e, block, i, current, steps, scheme),
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => widget.onAdd(block),
                  icon: const Icon(Icons.add),
                  label: const Text('Add exercise'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _exerciseTile(
    SessionExercise e,
    SessionBlock block,
    int index,
    WorkoutStep? current,
    List<WorkoutStep> steps,
    ColorScheme scheme,
  ) {
    final mine = steps.where((s) => s.exercise.id == e.id).toList();
    final done = mine.where((s) => s.isDone).length;
    final isCurrent = current?.exercise.id == e.id;
    final status = switch (e.status) {
      'skipped' => 'Skipped',
      'swapped_out' => 'Swapped out',
      _ => '$done of ${mine.length} done',
    };
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 20, right: 8),
      selected: isCurrent,
      selectedTileColor: scheme.secondaryContainer,
      leading: Icon(
        switch (e.status) {
          _ when isCurrent => Icons.play_arrow,
          'done' => Icons.check_circle,
          'skipped' || 'swapped_out' => Icons.remove_circle_outline,
          _ => Icons.radio_button_unchecked,
        },
        color: isCurrent || e.status == 'done'
            ? scheme.primary
            : scheme.onSurfaceVariant,
      ),
      title: Text(
        e.exerciseName,
        style: isActive(e)
            ? null
            : const TextStyle(decoration: TextDecoration.lineThrough),
      ),
      subtitle: Text(isCurrent ? 'Now · $status' : status),
      onTap: isActive(e) && e.status != 'done' ? () => widget.onJump(e) : null,
      trailing: e.status == 'swapped_out'
          ? null
          : PopupMenuButton<String>(
              onSelected: (choice) => switch (choice) {
                'skip' => _then(widget.onSkip(e)),
                'unskip' => _then(widget.onUnskip(e)),
                'swap' => widget.onSwap(e),
                'up' => _then(widget.onMove(e, -1)),
                _ => _then(widget.onMove(e, 1)),
              },
              itemBuilder: (context) => [
                if (e.status == 'skipped')
                  const PopupMenuItem(value: 'unskip', child: Text('Un-skip'))
                else ...[
                  const PopupMenuItem(value: 'skip', child: Text('Skip today')),
                  const PopupMenuItem(
                    value: 'swap',
                    child: Text('Swap for another'),
                  ),
                ],
                PopupMenuItem(
                  value: 'up',
                  enabled: index > 0,
                  child: const Text('Move up'),
                ),
                PopupMenuItem(
                  value: 'down',
                  enabled: index < block.exercises.length - 1,
                  child: const Text('Move down'),
                ),
              ],
            ),
    );
  }
}

String _phaseLabel(PhaseKind kind) => switch (kind) {
  PhaseKind.getReady => 'Get ready',
  PhaseKind.hold => 'Hold',
  PhaseKind.switchSides => 'Switch sides',
  PhaseKind.rest => 'Rest',
  PhaseKind.roundRest => 'Rest before the next round',
  PhaseKind.blockRest => 'Rest before the next block',
};

String _clock(Duration d) {
  final seconds = (d.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
