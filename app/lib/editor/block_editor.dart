// One block's card in an editor: its name, flow, rounds, rests and exercises.
part of 'workout_editor_screen.dart';

/// One block: its name, flow, rounds, rest and exercises.
class _BlockEditor extends StatefulWidget {
  const _BlockEditor({
    super.key,
    required this.placement,
    required this.defaultRestAfterExercise,
    required this.defaultRestBetweenRounds,
    required this.defaultRestBetweenSets,
    required this.onChanged,
    required this.onRemove,
    this.onMoveUp,
    this.onMoveDown,
    this.standalone = false,
  });

  final PlacementDraft placement;

  /// Edited on its own, not inside a workout: no moving, removing, per-workout
  /// rounds or separate copy.
  final bool standalone;

  /// Your account's rests, once they're loaded.
  final int? defaultRestAfterExercise;
  final int? defaultRestBetweenRounds;

  /// Straight sets' fallback, instead of the round rest.
  final int? defaultRestBetweenSets;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<_BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<_BlockEditor> {
  late final _name = TextEditingController(text: _block.name);

  BlockDraft get _block => widget.placement.block;

  void _changed(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  Future<void> _addExercise() async {
    final exercise = await pickExercise(context);
    if (exercise == null || !mounted) return;
    final entry = _entryFor(exercise);
    if (await editEntry(context, entry)) {
      _changed(() => _block.entries.add(entry));
    }
  }

  static EntryDraft _entryFor(Exercise e) => EntryDraft(
    exerciseId: e.id,
    exerciseName: e.name,
    sides: e.defaultSides,
    tracksReps: e.tracksReps,
    tracksDuration: e.tracksDuration,
    tracksWeight: e.tracksWeight,
    tracksDistance: e.tracksDistance,
    tracksBand: e.startsWithBand,
    bandKindId: e.bandKindId,
    resistance: e.defaultResistance,
    resistances: e.resistances,
  );

  @override
  Widget build(BuildContext context) {
    final block = _block;
    final scheme = Theme.of(context).colorScheme;
    final override = widget.placement.roundsOverride;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    inputFormatters: nameLimit,
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Block name',
                      hintText: 'e.g. Static stretching',
                    ),
                    onChanged: (v) => _changed(() => block.name = v),
                  ),
                ),
                if (!widget.standalone)
                  PopupMenuButton<String>(
                    onSelected: (action) => switch (action) {
                      'up' => widget.onMoveUp!(),
                      'down' => widget.onMoveDown!(),
                      _ => widget.onRemove(),
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'up',
                        enabled: widget.onMoveUp != null,
                        child: const Text('Move up'),
                      ),
                      PopupMenuItem(
                        value: 'down',
                        enabled: widget.onMoveDown != null,
                        child: const Text('Move down'),
                      ),
                      const PopupMenuItem(
                        value: 'remove',
                        child: Text('Remove from workout'),
                      ),
                    ],
                  ),
              ],
            ),
            if (block.isShared || block.fork) _sharedNotice(block, scheme),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'circuit', label: Text('Circuit')),
                    ButtonSegment(
                      value: 'straight_sets',
                      label: Text('Straight sets'),
                    ),
                  ],
                  selected: {block.flow},
                  onSelectionChanged: (s) =>
                      _changed(() => block.flow = s.first),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(block.flow == 'circuit' ? 'Rounds' : 'Sets each'),
                    IconButton(
                      onPressed: block.rounds > 1
                          ? () => _changed(() => block.rounds--)
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text('${block.rounds}'),
                    IconButton(
                      onPressed: () => _changed(() => block.rounds++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
              ],
            ),
            if (override != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'This workout does $override '
                      '${override == 1 ? 'round' : 'rounds'} of it.',
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () =>
                        _changed(() => widget.placement.roundsOverride = null),
                    child: Text('Use ${block.rounds}'),
                  ),
                ],
              ),
            _RestPicker(
              title: 'Rest between exercises',
              rest: block.restAfterExerciseS,
              defaultRest: widget.defaultRestAfterExercise,
              onChanged: (s) => _changed(() => block.restAfterExerciseS = s),
            ),
            // Only rests if the block repeats.
            if (block.rounds > 1 || (override ?? 0) > 1)
              _RestPicker(
                title: block.flow == 'circuit'
                    ? 'Rest between rounds'
                    : 'Rest between sets',
                rest: block.restBetweenRoundsS,
                defaultRest: block.flow == 'circuit'
                    ? widget.defaultRestBetweenRounds
                    : widget.defaultRestBetweenSets,
                onChanged: (s) => _changed(() => block.restBetweenRoundsS = s),
              ),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: block.entries.length,
              onReorderItem: (from, to) => _changed(
                () => block.entries.insert(to, block.entries.removeAt(from)),
              ),
              itemBuilder: (context, i) {
                final entry = block.entries[i];
                return ListTile(
                  key: ValueKey(entry.key),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_indicator),
                  ),
                  title: Text(entry.exerciseName),
                  subtitle: Consumer(
                    builder: (context, ref, _) =>
                        Text(_summary(entry, ref.watch(knownBandsProvider))),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close),
                    onPressed: () => _changed(() => block.entries.removeAt(i)),
                  ),
                  onTap: () async {
                    if (await editEntry(context, entry)) _changed(() {});
                  },
                );
              },
            ),
            OutlinedButton.icon(
              onPressed: _addExercise,
              icon: const Icon(Icons.add),
              label: const Text('Add exercise'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sharedNotice(BlockDraft block, ColorScheme scheme) {
    final others = block.otherWorkouts.join(', ');
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            block.fork ? Icons.call_split : Icons.link,
            size: 18,
            color: scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              block.fork
                  ? 'Separate copy: $others won\'t change.'
                  : widget.standalone
                  ? 'Used in $others. Changes apply there too.'
                  : 'Also in $others. Changes apply there too.',
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
          ),
          if (!widget.standalone)
            OutlinedButton(
              onPressed: () => _changed(() => block.fork = !block.fork),
              child: Text(block.fork ? 'Undo' : 'Make a separate copy'),
            ),
        ],
      ),
    );
  }

  static String _summary(EntryDraft e, Bands bands) => [
    if (e.tracksReps && e.targetReps != null)
      e.targetRepsMax != null
          ? '${e.targetReps}–${e.targetRepsMax} reps'
          : '${e.targetReps} reps',
    if (e.tracksDuration && e.targetDurationS != null)
      holdTarget(e.targetDurationS!, withReps: e.tracksReps),
    ?loadLabel(
      e.resistance,
      weight: e.tracksWeight && e.targetWeight != null
          ? formatLift(e.resistance, e.targetWeight!, e.targetWeightUnit!)
          : null,
      band: e.tracksBand && e.targetBandId != null
          ? bands.fullLabel(e.targetBandId)
          : null,
    ),
    if (e.sides != 'both_together') sidesLabel(e.sides),
    if (e.notes?.trim().isNotEmpty ?? false) e.notes!.trim(),
  ].join(' · ');
}

/// A rest in seconds, picked from [choices]; null uses [defaultRest].
class _RestPicker extends StatelessWidget {
  const _RestPicker({
    required this.title,
    required this.rest,
    required this.defaultRest,
    required this.onChanged,
    this.choices = const [0, 10, 15, 20, 30, 45, 60, 90, 120],
  });

  final String title;
  final int? rest;

  /// Your account's, once it's loaded.
  final int? defaultRest;
  final ValueChanged<int?> onChanged;
  final List<int> choices;

  static String _label(int s) => s == 0 ? 'None' : '$s s';

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(title)),
      DropdownButton<int?>(
        value: rest,
        onChanged: onChanged,
        items: [
          DropdownMenuItem(
            value: null,
            child: Text(
              defaultRest == null
                  ? 'Default'
                  : 'Default (${_label(defaultRest!)})',
            ),
          ),
          for (final s in {...choices, ?rest}.toList()..sort())
            DropdownMenuItem(value: s, child: Text(_label(s))),
        ],
      ),
    ],
  );
}
