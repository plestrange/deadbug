import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart' show formatWeight;
import '../editor/pickers.dart';
import '../history/history.dart' show historyProvider;
import '../models/exercise.dart' show sidesLabel;
import '../timer/cue_player.dart';
import '../timer/keep_alive.dart';
import '../timer/workout_timer.dart';
import 'flow.dart';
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
  (SetLog, String)? _lastLogged;

  WorkoutTimer? _timer;
  Timer? _ticker;
  final _cues = CuePlayer();
  String? _notified;

  SessionRepository get _repo => ref.read(sessionRepositoryProvider);

  @override
  void initState() {
    super.initState();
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
        _lastLogged = (log, _describe(step, log));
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
      _values = _session!.prefill(step);
      _valuesFor = step;
    }
    return _values!;
  }

  Future<void> _done(WorkoutStep step) async {
    final values = _currentValues(step);
    late SetLog logged;
    await _change((s) => logged = s.log(step, values));
    _valuesFor = null;
    setState(() => _lastLogged = (logged, _describe(step, logged)));
    HapticFeedback.mediumImpact();
    _timer?.stepLogged(step);
  }

  /// Take back the last log. Shown on screen rather than in a snackbar, which
  /// would cover the Done button.
  Future<void> _undo() async {
    final (logged, _) = _lastLogged!;
    _valuesFor = null;
    _lastLogged = null;
    _timer?.cancel();
    await _change((s) => s.undo(logged));
  }

  static String _describe(WorkoutStep step, SetLog log) => [
    '${step.exercise.exerciseName}${_sideText(step)}',
    if (log.reps != null) '${log.reps} reps',
    if (log.durationS != null) '${log.durationS} s',
    if (log.weight != null) formatWeight(log.weight!, log.weightUnit!),
  ].join(' · ');

  Future<void> _swap(SessionExercise original) async {
    final picked = await pickExercise(context);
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
          title: const Text('Finish now?'),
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
              child: const Text('Finish'),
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
    return Scaffold(
      appBar: AppBar(
        title: Text(session.name),
        actions: [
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
              'pause' => _pause(),
              _ => _finish(),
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
              const PopupMenuItem(
                value: 'finish',
                child: Text('Finish workout'),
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
                timer: _timer!,
                values: _currentValues(step),
                onChanged: () => setState(() {}),
                onDone: () => _done(step),
                onSkip: () {
                  _valuesFor = null;
                  _timer?.cancel();
                  _change((s) => s.skip(step.exercise));
                },
                onSwap: () => _swap(step.exercise),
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

/// One step: what to do, the numbers to log, and the Done button.
class _StepView extends StatelessWidget {
  const _StepView({
    required this.session,
    required this.step,
    required this.timer,
    required this.values,
    required this.onChanged,
    required this.onDone,
    required this.onSkip,
    required this.onSwap,
    required this.onUndo,
    this.lastLogged,
  });

  final Session session;
  final WorkoutStep step;
  final WorkoutTimer timer;
  final Values values;
  final VoidCallback onChanged;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final VoidCallback onSwap;
  final VoidCallback onUndo;

  /// e.g. "Clamshell (left) · 12 reps", while it can still be undone.
  final String? lastLogged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final e = step.exercise;
    final all = session.steps;
    final done = all.where((s) => s.isDone).length;
    final weightStep = values.weightUnit == 'kg' ? 2.5 : 5.0;
    final phase = timer.phase;
    final hold = isHold(step);
    // During a rest, this step is the one coming up.
    final upNext = phase != null && phase.isPause;
    // A running hold needs no numbers: the timer logs it.
    final showNumbers = !(hold && phase != null && !upNext);
    final (String label, VoidCallback action) = switch (phase?.kind) {
      null when hold => ('Start', timer.startHold),
      null => ('Done', onDone),
      PhaseKind.getReady => ('Start now', timer.finishNow),
      PhaseKind.hold => ('Done', timer.finishNow),
      _ => ('Skip rest', timer.finishNow),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(value: all.isEmpty ? 0 : done / all.length),
          const SizedBox(height: 12),
          Text(
            '${step.block.name} · Round ${step.round} of ${step.block.rounds}',
            style: text.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          if (upNext)
            Text(
              'Up next',
              style: text.labelLarge?.copyWith(color: scheme.primary),
            ),
          Text(e.exerciseName, style: text.displaySmall),
          if (step.side != null || e.sides == 'alternating')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  label: Text(switch (step.side) {
                    'left' => 'Left side',
                    'right' => 'Right side',
                    _ => sidesLabel(e.sides),
                  }, style: text.titleMedium),
                ),
              ),
            ),
          if (e.notes != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(e.notes!, style: text.bodyLarge),
            ),
          if (phase != null)
            _Countdown(timer: timer, phase: phase)
          else if (hold)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                '${e.targetDurationS} s hold. Start counts you in.',
                style: text.titleMedium,
              ),
            ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [
                if (showNumbers && !hold && e.tracksReps)
                  _NumberRow(
                    label: e.targetRepsMax != null
                        ? 'Reps (target ${e.targetReps}–${e.targetRepsMax})'
                        : 'Reps',
                    value: values.reps?.toDouble(),
                    step: 1,
                    format: (v) => '${v.toInt()}',
                    onChanged: (v) {
                      values.reps = v?.toInt();
                      onChanged();
                    },
                  ),
                if (showNumbers && !hold && e.tracksDuration)
                  _NumberRow(
                    label: 'Seconds',
                    value: values.durationS?.toDouble(),
                    step: 5,
                    format: (v) => '${v.toInt()}',
                    onChanged: (v) {
                      values.durationS = v?.toInt();
                      onChanged();
                    },
                  ),
                if (showNumbers && e.tracksWeight) ...[
                  _NumberRow(
                    label: 'Weight',
                    value: values.weight,
                    step: weightStep,
                    decimals: true,
                    format: (v) => formatWeight(v, '').trim(),
                    onChanged: (v) {
                      values.weight = v;
                      onChanged();
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final unit in ['lb', 'kg'])
                        ChoiceChip(
                          label: Text(unit),
                          selected: values.weightUnit == unit,
                          onSelected: (_) {
                            values.weightUnit = unit;
                            onChanged();
                          },
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (lastLogged != null)
            TextButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo),
              label: Text('Undo $lastLogged', overflow: TextOverflow.ellipsis),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: onSkip,
                icon: const Icon(Icons.skip_next),
                label: const Text('Skip exercise'),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: onSwap,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Swap'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 80,
            child: FilledButton(
              onPressed: action,
              style: FilledButton.styleFrom(
                textStyle: text.headlineSmall,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              child: Text(label),
            ),
          ),
        ],
      ),
    );
  }
}

/// A number with big − and + buttons. Tap the number to type it.
class _NumberRow extends StatelessWidget {
  const _NumberRow({
    required this.label,
    required this.value,
    required this.step,
    required this.format,
    required this.onChanged,
    this.decimals = false,
  });

  final String label;
  final double? value;
  final double step;
  final String Function(double) format;
  final ValueChanged<double?> onChanged;
  final bool decimals;

  Future<void> _type(BuildContext context) async {
    final controller = TextEditingController(
      text: value == null ? '' : format(value!),
    );
    final typed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.numberWithOptions(decimal: decimals),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              decimals ? RegExp(r'^\d{0,5}(\.\d{0,2})?') : RegExp(r'^\d{0,5}'),
            ),
          ],
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (typed != null) onChanged(double.tryParse(typed));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.titleMedium)),
          IconButton.filledTonal(
            iconSize: 32,
            onPressed: value == null || value! <= 0
                ? null
                : () => onChanged((value! - step).clamp(0, 99999)),
            icon: const Icon(Icons.remove),
          ),
          InkWell(
            onTap: () => _type(context),
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 96,
              child: Text(
                value == null ? '–' : format(value!),
                textAlign: TextAlign.center,
                style: text.displaySmall,
              ),
            ),
          ),
          IconButton.filledTonal(
            iconSize: 32,
            onPressed: () => onChanged((value ?? 0) + step),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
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
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.emoji_events_outlined, size: 72),
          const SizedBox(height: 16),
          Text('All done!', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text('${session.setsLogged} sets logged'),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: onFinish,
            child: const Text('Finish workout'),
          ),
          if (lastLogged != null)
            TextButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo),
              label: Text('Undo $lastLogged'),
            ),
        ],
      ),
    ),
  );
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
  });

  final Session session;
  final ValueChanged<SessionExercise> onJump;
  final Future<void> Function(SessionExercise) onSkip;
  final Future<void> Function(SessionExercise) onUnskip;
  final ValueChanged<SessionExercise> onSwap;
  final Future<void> Function(SessionExercise, int) onMove;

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
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final block in session.blocks) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                '${block.name} · ${block.rounds} '
                '${block.flow == 'circuit' ? 'rounds' : 'sets each'}',
                style: text.titleMedium,
              ),
            ),
            for (final (i, e) in block.exercises.indexed)
              _exerciseTile(e, block, i, current, steps, scheme),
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
      selected: isCurrent,
      selectedTileColor: scheme.secondaryContainer,
      leading: Icon(switch (e.status) {
        _ when isCurrent => Icons.play_arrow,
        'done' => Icons.check_circle,
        'skipped' || 'swapped_out' => Icons.remove_circle_outline,
        _ => Icons.radio_button_unchecked,
      }),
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

/// The running countdown: what it is, the time left, and pause.
class _Countdown extends StatelessWidget {
  const _Countdown({required this.timer, required this.phase});

  final WorkoutTimer timer;
  final Phase phase;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final left = timer.remaining;
    final hold = phase.kind == PhaseKind.hold;
    return Card(
      margin: const EdgeInsets.only(top: 16),
      color: hold ? scheme.primaryContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_phaseLabel(phase.kind), style: text.titleLarge),
                ),
                IconButton(
                  iconSize: 36,
                  tooltip: timer.isPaused ? 'Resume' : 'Pause',
                  onPressed: timer.isPaused ? timer.resume : timer.pause,
                  icon: Icon(timer.isPaused ? Icons.play_arrow : Icons.pause),
                ),
              ],
            ),
            Text(
              _clock(left),
              style: text.displayLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: LinearProgressIndicator(
                value: phase.totalS == 0
                    ? 0
                    : 1 - left.inMilliseconds / (phase.totalS * 1000),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
