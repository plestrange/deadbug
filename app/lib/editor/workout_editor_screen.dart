import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../folders/folders.dart';
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../providers.dart';
import '../models/hold.dart';
import 'draft.dart';
import 'entry_dialog.dart';
import 'pickers.dart';
import '../text_limits.dart';

/// Create a workout, or edit one ([id] is the version being edited).
///
/// Everything on the screen is saved together as a new version, including
/// changes to blocks; changing a shared block updates the other workouts too.
class WorkoutEditorScreen extends ConsumerStatefulWidget {
  const WorkoutEditorScreen({super.key, this.id});

  final String? id;

  @override
  ConsumerState<WorkoutEditorScreen> createState() =>
      _WorkoutEditorScreenState();
}

class _WorkoutEditorScreenState extends ConsumerState<WorkoutEditorScreen> {
  WorkoutDraft? _draft;
  String _saved = ''; // the draft as last loaded, to spot unsaved changes
  String? _loadError;
  bool _saving = false;
  final _name = TextEditingController();
  final _notes = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load(widget.id);
  }

  bool get _dirty => _draft != null && jsonEncode(_draft!.toJson()) != _saved;

  Future<void> _load(String? id) async {
    setState(() => _loadError = null);
    try {
      final draft = id == null
          ? WorkoutDraft()
          : WorkoutDraft.fromJson(
              (await ref.read(apiClientProvider).get('/workouts/$id'))
                  as Map<String, dynamic>,
            );
      setState(() {
        _draft = draft;
        _saved = jsonEncode(draft.toJson());
        _name.text = draft.name;
        _notes.text = draft.notes ?? '';
      });
    } on ApiException catch (e) {
      setState(() => _loadError = e.message);
    }
  }

  /// The current version of the workout that [id] is an older version of.
  Future<String> _latestVersion(String id) async {
    final api = ref.read(apiClientProvider);
    var json = await api.get('/workouts/$id');
    while (json['superseded_by'] != null) {
      json = await api.get('/workouts/${json['superseded_by']}');
    }
    return json['id'] as String;
  }

  String? _problem() {
    final draft = _draft!;
    if (draft.name.trim().isEmpty) return 'Give the workout a name';
    for (final p in draft.placements) {
      if (p.block.name.trim().isEmpty) return 'Every block needs a name';
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      _snack(problem);
      return;
    }
    setState(() => _saving = true);
    final api = ref.read(apiClientProvider);
    final draft = _draft!;
    try {
      final json = draft.id == null
          ? await api.post('/workouts', draft.toJson())
          : await api.put('/workouts/${draft.id}', draft.toJson());
      ref.invalidate(fetchedWorkoutsProvider);
      ref.invalidate(workoutProvider);
      ref.invalidate(blocksProvider);
      ref.invalidate(foldersProvider);
      _saved = jsonEncode(draft.toJson());
      if (mounted) context.go('/workouts/${json['id']}');
    } on ApiException catch (e) {
      setState(() => _saving = false);
      if (_isStale(e) && draft.id != null) {
        await _reloadAfterConflict(e.message, draft.id!);
      } else {
        _snack(e.message);
      }
    }
  }

  Future<void> _reloadAfterConflict(String message, String staleId) async {
    await _sayReloading(context, message);
    final String latest;
    try {
      latest = await _latestVersion(staleId);
    } on ApiException catch (e) {
      // No signal, or deleted since: the changes stay, and it says why.
      _snack(e.message);
      return;
    }
    if (!mounted) return;
    if (latest == staleId) {
      await _load(staleId);
    } else {
      ref.invalidate(fetchedWorkoutsProvider);
      context.go('/workouts/$latest/edit');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addNewBlock() async {
    setState(() {
      _draft!.placements.add(PlacementDraft(block: BlockDraft()));
    });
  }

  Future<void> _addExistingBlock() async {
    final json = await pickBlock(context, folderId: _draft!.folder?.id);
    if (json == null) return;
    setState(() {
      _draft!.placements.add(
        PlacementDraft(block: BlockDraft.fromJson(json, workoutId: _draft!.id)),
      );
    });
  }

  void _move(int from, int to) {
    setState(() {
      final placements = _draft!.placements;
      placements.insert(to, placements.removeAt(from));
    });
  }

  Future<bool> _confirmDiscard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your changes to this workout aren\'t saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final me = ref.watch(meProvider).value;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _confirmDiscard() && context.mounted) {
          _saved = jsonEncode(draft!.toJson());
          context.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.id == null ? 'New workout' : 'Edit workout'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: draft == null || _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
          ],
        ),
        body: _loadError != null
            ? Center(child: Text(_loadError!))
            : draft == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextField(
                        inputFormatters: nameLimit,
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: 'Workout name',
                          hintText: 'e.g. PT routine',
                        ),
                        onChanged: (v) => setState(() => draft.name = v),
                      ),
                      TextField(
                        inputFormatters: textLimit,
                        controller: _notes,
                        decoration: const InputDecoration(labelText: 'Notes'),
                        maxLines: null,
                        onChanged: (v) => setState(() => draft.notes = v),
                      ),
                      FolderField(
                        folder: draft.folder,
                        onChanged: (f) => setState(() => draft.folder = f),
                      ),
                      const SizedBox(height: 8),
                      for (final (i, p) in draft.placements.indexed)
                        _BlockEditor(
                          key: ValueKey(p.key),
                          placement: p,
                          defaultRestAfterExercise:
                              me?['default_rest_after_exercise_s'] as int?,
                          defaultRestBetweenRounds:
                              me?['default_rest_between_rounds_s'] as int?,
                          defaultRestBetweenSets:
                              me?['default_rest_between_sets_s'] as int? ?? 150,
                          onChanged: () => setState(() {}),
                          onMoveUp: i == 0 ? null : () => _move(i, i - 1),
                          onMoveDown: i == draft.placements.length - 1
                              ? null
                              : () => _move(i, i + 1),
                          onRemove: () =>
                              setState(() => draft.placements.removeAt(i)),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _addNewBlock,
                            icon: const Icon(Icons.add),
                            label: const Text('New block'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _addExistingBlock,
                            icon: const Icon(Icons.library_add_outlined),
                            label: const Text('One of my blocks'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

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
            _restPicker(
              'Rest between exercises',
              block.restAfterExerciseS,
              widget.defaultRestAfterExercise,
              (s) => block.restAfterExerciseS = s,
            ),
            // Only rests if the block repeats.
            if (block.rounds > 1 || (override ?? 0) > 1)
              _restPicker(
                block.flow == 'circuit'
                    ? 'Rest between rounds'
                    : 'Rest between sets',
                block.restBetweenRoundsS,
                block.flow == 'circuit'
                    ? widget.defaultRestBetweenRounds
                    : widget.defaultRestBetweenSets,
                (s) => block.restBetweenRoundsS = s,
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

  static const _restChoices = [0, 10, 15, 20, 30, 45, 60, 90, 120];

  /// A rest in seconds; null uses [defaultRest].
  Widget _restPicker(
    String title,
    int? rest,
    int? defaultRest,
    void Function(int?) onChanged,
  ) {
    String label(int s) => s == 0 ? 'None' : '$s s';
    return Row(
      children: [
        Expanded(child: Text(title)),
        DropdownButton<int?>(
          value: rest,
          onChanged: (s) => _changed(() => onChanged(s)),
          items: [
            DropdownMenuItem(
              value: null,
              child: Text(
                defaultRest == null
                    ? 'Default'
                    : 'Default (${label(defaultRest)})',
              ),
            ),
            for (final s in {..._restChoices, ?rest}.toList()..sort())
              DropdownMenuItem(value: s, child: Text(label(s))),
          ],
        ),
      ],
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

/// The API's refusal of a save because what's being edited changed elsewhere
/// since it was opened (plans.StaleVersion). Only that one replaces the
/// changes on screen: any other 409, such as one added later for a name
/// clash, keeps them and just says why. Known by its code; the text check is
/// for an API from before the code, and can go once every deployed API sends
/// it (from PR #68 on).
bool _isStale(ApiException e) =>
    e.statusCode == 409 &&
    (e.code == 'stale_version' ||
        e.message.contains('changed since you opened it'));

/// Say a save was refused because what's being edited changed elsewhere
/// since the editor opened ([message] is the API's), and that the latest
/// version replaces the changes on screen.
Future<void> _sayReloading(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Not saved'),
        content: Text(
          '$message\n\nYour changes on this screen will be replaced with the '
          'latest version.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Reload'),
          ),
        ],
      ),
    );

/// Make a block on its own, or change one: from the Blocks view. Changes to a
/// block reach every workout that uses it.
class BlockEditorScreen extends ConsumerStatefulWidget {
  const BlockEditorScreen({super.key, this.id});

  /// The block to change; null for a new block.
  final String? id;

  @override
  ConsumerState<BlockEditorScreen> createState() => _BlockEditorScreenState();
}

class _BlockEditorScreenState extends ConsumerState<BlockEditorScreen> {
  PlacementDraft?
  _draft; // the editor works on a placement; this has no workout
  String _saved = '';
  String? _loadError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _dirty =>
      _draft != null && jsonEncode(_draft!.block.toJson()) != _saved;

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final block = widget.id == null
          ? BlockDraft()
          : BlockDraft.fromJson(
              (await ref.read(apiClientProvider).get('/blocks/${widget.id}'))
                  as Map<String, dynamic>,
            );
      setState(() {
        _draft = PlacementDraft(block: block);
        _saved = jsonEncode(block.toJson());
      });
    } on ApiException catch (e) {
      setState(() => _loadError = e.message);
    }
  }

  Future<void> _save() async {
    final block = _draft!.block;
    if (block.name.trim().isEmpty) {
      _snack('Give the block a name');
      return;
    }
    setState(() => _saving = true);
    final api = ref.read(apiClientProvider);
    try {
      if (block.id == null) {
        await api.post('/blocks', block.toJson());
      } else {
        await api.put('/blocks/${block.id}', block.toJson());
      }
      ref.invalidate(blocksProvider);
      ref.invalidate(foldersProvider);
      // Workouts that use it get new versions.
      ref.invalidate(fetchedWorkoutsProvider);
      ref.invalidate(workoutProvider);
      _saved = jsonEncode(block.toJson());
      if (mounted) _leave();
    } on ApiException catch (e) {
      setState(() => _saving = false);
      // Changed elsewhere since this opened: saving the same draft again would
      // be refused every time, so take the latest version.
      if (_isStale(e) && block.id != null) {
        await _reloadAfterConflict(e.message, block.id!);
      } else if (_deletedElsewhere(e) && block.id != null) {
        _gone(e.message);
      } else {
        _snack(e.message);
      }
    }
  }

  Future<void> _reloadAfterConflict(String message, String staleId) async {
    await _sayReloading(context, message);
    final String latest;
    try {
      latest = await _latestVersion(staleId);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (_deletedElsewhere(e)) {
        _gone(e.message);
      } else {
        // No signal or a server error: the changes stay, to save again.
        _snack(e.message);
      }
      return;
    }
    if (!mounted) return;
    if (latest == staleId) {
      await _load();
    } else {
      _saved = jsonEncode(_draft!.block.toJson()); // replaced, not discarded
      ref.invalidate(blocksProvider);
      context.go('/workouts/blocks/$latest/edit');
    }
  }

  static bool _deletedElsewhere(ApiException e) =>
      e.statusCode == 404 && e.message == 'Block not found';

  /// Deleted elsewhere: say so in place of the editor. Nothing is left to save
  /// or delete, so leaving doesn't ask about the changes.
  void _gone(String message) => setState(() {
    _draft = null;
    _loadError = message;
  });

  /// The block's current version: [id] or a later one.
  Future<String> _latestVersion(String id) async {
    final api = ref.read(apiClientProvider);
    var json = await api.get('/blocks/$id');
    while (json['superseded_by'] != null) {
      json = await api.get('/blocks/${json['superseded_by']}');
    }
    return json['id'] as String;
  }

  Future<void> _delete(String id, BlockDraft block) async {
    final deleted = await deleteBlock(
      context,
      ref,
      id: id,
      // As saved, not as edited on this screen.
      name: (jsonDecode(_saved) as Map)['name'] as String,
      usedIn: block.otherWorkouts,
    );
    if (deleted && mounted) {
      _saved = jsonEncode(block.toJson()); // nothing left to discard
      _leave();
    }
  }

  void _leave() => context.canPop() ? context.pop() : context.go('/workouts');

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirmDiscard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your changes to this block aren\'t saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final me = ref.watch(meProvider).value;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _confirmDiscard() && context.mounted) {
          _saved = jsonEncode(draft!.block.toJson());
          _leave();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.id == null ? 'New block' : 'Edit block'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton(
                onPressed: draft == null || _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
            if (draft?.block.id case final id?)
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (_) => _delete(id, draft!.block),
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
          ],
        ),
        body: _loadError != null
            ? Center(child: Text(_loadError!))
            : draft == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      FolderField(
                        folder: draft.block.folder,
                        onChanged: (f) => setState(() => draft.block.moveTo(f)),
                      ),
                      const SizedBox(height: 8),
                      _BlockEditor(
                        placement: draft,
                        standalone: true,
                        defaultRestAfterExercise:
                            me?['default_rest_after_exercise_s'] as int?,
                        defaultRestBetweenRounds:
                            me?['default_rest_between_rounds_s'] as int?,
                        defaultRestBetweenSets:
                            me?['default_rest_between_sets_s'] as int? ?? 150,
                        onChanged: () => setState(() {}),
                        onRemove: () {},
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// Delete a block, after asking. One that's in a workout isn't deleted: you're
/// told which workouts to take it out of first. Returns whether it was
/// deleted.
Future<bool> deleteBlock(
  BuildContext context,
  WidgetRef ref, {
  required String id,
  required String name,
  required List<String> usedIn,
}) async {
  if (usedIn.isNotEmpty) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$name is in use'),
        content: Text(
          'It\'s in ${usedIn.join(', ')}. Take it out of '
          '${usedIn.length == 1 ? 'that workout' : 'those workouts'} first, '
          'then you can delete it.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return false;
  }
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        title: Text('Delete $name?'),
        content: const Text('Past workouts that used it keep their copy.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
  if (sure != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(apiClientProvider).delete('/blocks/$id');
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
  ref.invalidate(blocksProvider);
  ref.invalidate(foldersProvider);
  messenger.showSnackBar(SnackBar(content: Text('Deleted $name')));
  return true;
}
