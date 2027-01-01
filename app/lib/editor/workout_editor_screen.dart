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

part 'block_editor.dart';
part 'block_editor_screen.dart';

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
                      for (final (i, p) in draft.placements.indexed) ...[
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
                        // Between the cards: it's this workout's, not the
                        // block's, which other workouts may share.
                        if (i < draft.placements.length - 1)
                          Padding(
                            key: ValueKey('rest-${p.key}'),
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                            child: _RestPicker(
                              title: 'Rest between blocks',
                              rest: p.restAfterBlockSOverride,
                              defaultRest:
                                  me?['default_rest_after_block_s'] as int?,
                              choices: const [0, 30, 60, 90, 120, 180, 240],
                              onChanged: (s) =>
                                  setState(() => p.restAfterBlockSOverride = s),
                            ),
                          ),
                      ],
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
