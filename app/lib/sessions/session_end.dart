// Ending a workout: ending early, the all-done summary and the overview of every step.
part of 'session_screen.dart';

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
    required this.targetOf,
    required this.onJump,
    required this.onSkip,
    required this.onUnskip,
    required this.onSwap,
    required this.onMove,
    required this.onAdd,
  });

  final Session session;

  /// What an exercise needs: its reps, hold and load.
  final String Function(SessionExercise) targetOf;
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
    final target = isActive(e) ? widget.targetOf(e) : '';
    final statusText = Text(isCurrent ? 'Now · $status' : status);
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
      subtitle: target.isEmpty
          ? statusText
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                statusText,
              ],
            ),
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
