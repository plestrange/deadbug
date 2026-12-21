// What shows while resting or paused: the pause panel and the block coming next.
part of 'session_screen.dart';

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

/// What an exercise needs: "8–10 reps · each side · 35 lb". The load is what
/// its next set starts at ([v]), so it's there without a target too.
String _targetLine(SessionExercise e, Values v, Bands bands) => [
  if (e.tracksReps && e.targetReps != null && e.targetRepsMax != null)
    '${e.targetReps}–${e.targetRepsMax} reps'
  else if (e.tracksReps && (e.targetReps ?? v.reps) != null)
    '${e.targetReps ?? v.reps} reps',
  if (e.tracksDuration && v.durationS != null)
    holdTarget(v.durationS!, withReps: e.tracksReps),
  if (e.sides != 'both_together') sidesLabel(e.sides).toLowerCase(),
  ?loadLabel(
    e.resistance,
    weight: e.tracksWeight && v.weight != null
        ? formatLift(e.resistance, v.weight!, v.weightUnit ?? '')
        : null,
    band: e.tracksBand && v.bandId != null ? bands.fullLabel(v.bandId) : null,
  ),
].join(' · ');

/// The block coming up, during the rest before it: each exercise with its
/// target, the first one marked.
class _NextBlock extends ConsumerWidget {
  const _NextBlock({
    required this.session,
    required this.block,
    required this.exercises,
    required this.upNext,
  });

  final Session session;
  final SessionBlock block;
  final List<SessionExercise> exercises;
  final SessionExercise upNext;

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
            target: _targetLine(e, _startingValues(session, e, bands), bands),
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
