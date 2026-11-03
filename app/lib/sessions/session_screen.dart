import 'dart:async';
import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart'
    show EntryDraft, convertWeight, formatWeight, showWeight;
import '../editor/entry_dialog.dart';
import '../editor/pickers.dart';
import '../history/history.dart' show historyProvider;
import '../models/exercise.dart' show sidesLabel;
import '../theme.dart';
import '../timer/cue_player.dart';
import '../timer/keep_alive.dart';
import '../timer/workout_timer.dart';
import 'flow.dart';
import 'number_row.dart';
import 'session.dart';
import 'session_repository.dart';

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

  /// The last thing logged, and how to describe it, for Undo.
  (List<SetLog>, String)? _lastLogged;

  WorkoutTimer? _timer;
  Timer? _ticker;
  final _cues = CuePlayer();
  String? _notified;

  SessionRepository get _repo => ref.read(sessionRepositoryProvider);

  @override
  void initState() {
    super.initState();
    // Upright for the whole workout, however the phone is put down.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _initCues();
    _load();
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
    _ticker?.cancel();
    _timer?.dispose();
    _cues.dispose();
    letGo();
    SystemChrome.setPreferredOrientations([]); // the rest of the app rotates
    super.dispose();
  }

  void _startTimer(Session session) {
    final timer = WorkoutTimer(
      session,
      onLogged: (log) {
        // A hold finished by itself: save it, and offer Undo.
        final step = session.steps.firstWhere(
          (s) => s.exercise.sets.contains(log),
        );
        _lastLogged = ([log], _describe(step, log));
        _valuesFor = null;
        _change((_) {});
      },
      onCue: (cue, words) => _cues.play(cue, words),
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
    return _values!;
  }

  Future<void> _done(WorkoutStep step) async {
    final values = _currentValues(step);
    final together = _session!.doneTogether(step);
    final logged = <SetLog>[];
    await _change((s) {
      for (final each in together) {
        logged.add(s.log(each, values));
      }
    });
    _valuesFor = null;
    setState(
      () => _lastLogged = (
        logged,
        _describe(step, logged.first, bothSides: together.length > 1),
      ),
    );
    HapticFeedback.mediumImpact();
    _timer?.stepLogged(together.last);
  }

  /// Take back the last log. Shown on screen rather than in a snackbar, which
  /// would cover the Done button.
  Future<void> _undo() async {
    final (logged, _) = _lastLogged!;
    _valuesFor = null;
    _lastLogged = null;
    _timer?.cancel();
    await _change((s) {
      for (final log in logged.reversed) {
        s.undo(log);
      }
    });
  }

  static String _describe(
    WorkoutStep step,
    SetLog log, {
    bool bothSides = false,
  }) => [
    step.exercise.exerciseName +
        (bothSides ? ' (each side)' : _sideText(step)),
    if (log.reps != null) '${log.reps} reps',
    if (log.durationS != null) '${log.durationS} s',
    if (log.weight != null) formatWeight(log.weight!, log.weightUnit!),
  ].join(' · ');

  Future<void> _swap(SessionExercise original) async {
    final picked = await pickExercise(
      context,
      title: 'Swap ${original.exerciseName} for…',
      note: 'Today only. ${_session!.name} stays the same.',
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
        notes: notes.isEmpty ? null : notes,
        duringWorkout: true,
      ),
    );
  }

  Future<void> _pause() async {
    _timer?.cancel();
    unawaited(letGo()); // don't hold up leaving the screen
    await _change((s) => s.pause());
    if (mounted) context.go('/workouts');
  }

  Future<void> _finish() async {
    final session = _session!;
    if (!session.allDone) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('End the workout now?'),
          content: const Text(
            'Anything not done yet is left as not done. You can\'t add '
            'to this workout afterwards.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep going'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('End workout'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    _timer?.cancel();
    unawaited(letGo()); // don't hold up leaving the screen
    await _change((s) => s.finish());
    ref.invalidate(historyProvider); // it updates again once uploaded
    if (mounted) context.go('/workouts');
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
      onUnskip: (e) => _change((s) => s.unskip(e)),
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
    if (session == null) {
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
            TextButton(
              onPressed: _finish,
              style: TextButton.styleFrom(foregroundColor: fg),
              child: const Text('End'),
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
                lastLogged: _lastLogged?.$2,
                onUndo: _undo,
              )
            : _StepView(
                session: session,
                step: step,
                timer: timer,
                values: _currentValues(step),
                screen: screen,
                phases: phases,
                onChanged: () => setState(() {}),
                onDone: () => _done(step),
                onSkip: () {
                  _valuesFor = null;
                  _timer?.cancel();
                  _change((s) => s.skip(step.exercise));
                },
                onSwap: () => _swap(step.exercise),
                onPauseForLater: _pause,
                lastLogged: _lastLogged?.$2,
                onUndo: _undo,
              ),
      ),
    );
  }
}

String _sideText(WorkoutStep step) => switch (step.side) {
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
    required this.screen,
    required this.phases,
    required this.onChanged,
    required this.onDone,
    required this.onSkip,
    required this.onSwap,
    required this.onPauseForLater,
    required this.onUndo,
    this.lastLogged,
  });

  final Session session;
  final WorkoutStep step;
  final WorkoutTimer timer;
  final Values values;

  /// The full-screen phase colour, or null for the light screen.
  final Color? screen;
  final PhaseColors phases;
  final VoidCallback onChanged;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final VoidCallback onSwap;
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
    final weightStep = values.weightUnit == 'kg' ? 2.5 : 5.0;
    final phase = timer.phase;
    final hold = isHold(step);
    final bothSides = session.doneTogether(step).length > 1;
    // During a pause, this step is the one coming up.
    final upNext = phase != null && phase.isPause;
    // Getting ready for, or doing, a hold.
    final working = phase != null && !phase.isPause;
    final timerPaused = timer.isPaused;
    // A running hold needs no numbers: the timer logs it.
    final showNumbers = !(hold && phase != null && !upNext);
    final (String label, IconData icon, VoidCallback action) =
        switch (phase?.kind) {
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
            step.side == null ? 'Start now' : 'Start ${step.side} side now',
            Icons.play_arrow_rounded,
            timer.finishNow,
          ),
          _ => ('Skip rest', Icons.skip_next_rounded, timer.finishNow),
        };
    final roundWord = step.block.flow == 'circuit' ? 'Round' : 'Set';

    // What comes after a running hold, e.g. "Then: switch sides · 5 s".
    String? then;
    if (phase?.kind == PhaseKind.hold && !timerPaused) {
      final next = session.nextAfter(step);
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
      backgroundColor: dark ? Colors.transparent : scheme.surfaceContainerLowest,
      side: BorderSide(
        color: dark
            ? phases.onPhase.withValues(alpha: 0.6)
            : scheme.outlineVariant,
        width: dark ? 1.5 : 1,
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BlockProgress(
            steps: all,
            current: step.block,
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
                if (upNext) ...[
                  _PausePanel(
                    timer: timer,
                    phase: phase,
                    color: phases.restPanel,
                  ),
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
                    if (hold) _Pill('${e.targetDurationS} s hold', dark: dark),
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
                if (working && phase.kind == PhaseKind.getReady)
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
                    label: 'Seconds',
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
                    format: (v) => '${v.toInt()}',
                    onChanged: (v) {
                      values.durationS = v?.toInt();
                      onChanged();
                    },
                  ),
                if (showNumbers && e.tracksWeight)
                  NumberCard(
                    label: 'Weight',
                    hint: e.last?.weight == null
                        ? null
                        : 'Last ${showWeight(e.last!.weight!, e.last!.weightUnit ?? session.defaultWeightUnit, session.defaultWeightUnit)}'
                              .trim(),
                    unit: values.weightUnit,
                    value: values.weight,
                    step: weightStep,
                    decimals: true,
                    format: (v) => formatWeight(v, '').trim(),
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
                  ),
              ],
            ),
          ),
          if (lastLogged != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onUndo,
                style: TextButton.styleFrom(foregroundColor: fgMuted),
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
                      backgroundColor: dark ? phases.onPhase : scheme.primary,
                      foregroundColor: dark
                          ? DeadBugColors.ink
                          : scheme.onPrimary,
                      iconColor: dark ? screen : scheme.onPrimary,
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

/// The workout's progress, one segment per block, each as wide as its share
/// of the steps. The current block is full strength, the others muted.
class _BlockProgress extends StatelessWidget {
  const _BlockProgress({
    required this.steps,
    required this.current,
    required this.color,
    required this.backgroundColor,
  });

  final List<WorkoutStep> steps;
  final SessionBlock current;
  final Color color;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    // Steps run block by block, so consecutive runs are the blocks.
    final segments = <List<WorkoutStep>>[];
    for (final step in steps) {
      if (segments.isEmpty || segments.last.first.block != step.block) {
        segments.add([]);
      }
      segments.last.add(step);
    }
    if (segments.isEmpty) segments.add([]);
    return Row(
      children: [
        for (final (i, segment) in segments.indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            flex: segment.isEmpty ? 1 : segment.length,
            child: LinearProgressIndicator(
              value: segment.isEmpty
                  ? 0
                  : segment.where((s) => s.isDone).length / segment.length,
              minHeight: 14,
              borderRadius: BorderRadius.circular(7),
              color: segment.isNotEmpty && segment.first.block == current
                  ? color
                  : color.withValues(alpha: 0.45),
              backgroundColor: backgroundColor,
            ),
          ),
        ],
      ],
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

/// A rest or side switch: the countdown in a soft panel, with pause.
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
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 20),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_phaseLabel(phase.kind), style: text.titleLarge),
              ),
              IconButton.filled(
                tooltip: timer.isPaused ? 'Resume' : 'Pause',
                onPressed: timer.isPaused ? timer.resume : timer.pause,
                iconSize: 26,
                style: IconButton.styleFrom(
                  fixedSize: const Size(52, 52),
                  backgroundColor: scheme.surfaceContainerLowest,
                  foregroundColor: scheme.onSurface,
                ),
                icon: Icon(
                  timer.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                ),
              ),
            ],
          ),
          Text(
            _clock(left),
            style: text.displayLarge?.copyWith(fontSize: 96, height: 1.05),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: LinearProgressIndicator(
              value: phase.totalS == 0
                  ? 0
                  : 1 - left.inMilliseconds / (phase.totalS * 1000),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: scheme.surfaceContainerLowest,
            ),
          ),
        ],
      ),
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
      }}${[
        if (s.weight != null) showWeight(s.weight!, s.weightUnit!, unit),
        if (s.reps != null) '${s.reps}',
        if (s.durationS != null) '${s.durationS} s',
      ].join(' × ')}',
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
            onChanged: (v) => session.notes = v.trim().isEmpty ? null : v.trim(),
          ),
          if (lastLogged != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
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
                child: TextButton.icon(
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
