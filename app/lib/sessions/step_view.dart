// The current step of a workout: what to do now and its controls.
part of 'session_screen.dart';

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
    required this.targetOf,
    required this.step,
    required this.timer,
    required this.values,
    required this.bands,
    required this.screen,
    required this.phases,
    required this.onChanged,
    required this.onHoldTime,
    required this.onDone,
    required this.onSkip,
    required this.onSwap,
    required this.onResistance,
    required this.onPauseForLater,
    required this.onUndo,
    this.lastLogged,
  });

  final Session session;

  /// What an exercise needs: its reps, hold and load.
  final String Function(SessionExercise) targetOf;
  final WorkoutStep step;
  final WorkoutTimer timer;
  final Values values;
  final Bands bands;

  /// The full-screen phase colour, or null for the light screen.
  final Color? screen;
  final PhaseColors phases;
  final VoidCallback onChanged;

  /// Hold this exercise for so many seconds from now on.
  final ValueChanged<int> onHoldTime;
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
    // A hold's length can change until it's about to begin. Counting in is too
    // quick for it, unless that's paused.
    final canSetHold =
        hold &&
        (phase == null ||
            upNext ||
            phase.kind == PhaseKind.switchSides ||
            phase.kind == PhaseKind.getReady && timerPaused);
    final holdTime = !canSetHold
        ? null
        : NumberCard(
            label: holdField(withReps: false),
            hint: _hint(
              null,
              e.last?.durationS == null ? null : '${e.last!.durationS} s',
            ),
            value: e.targetDurationS!.toDouble(),
            step: 5,
            smallStep: 1,
            lowest: 1,
            format: (v) => '${v.toInt()}',
            onChanged: (v) {
              if (v != null) onHoldTime(v.toInt());
            },
          );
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
                    targetOf: targetOf,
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
                  if (holdTime != null) ...[
                    const SizedBox(height: 12),
                    holdTime,
                  ],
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
                      if (hold && holdTime == null)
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
                  ?holdTime,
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

String _phaseLabel(PhaseKind kind) => switch (kind) {
  PhaseKind.getReady => 'Get ready',
  PhaseKind.hold => 'Hold',
  PhaseKind.switchSides => 'Switch sides',
  PhaseKind.rest => 'Rest',
  PhaseKind.roundRest => 'Rest before the next round',
  PhaseKind.blockRest => 'Rest before the next block',
};
