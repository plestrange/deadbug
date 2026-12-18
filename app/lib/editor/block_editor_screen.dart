// Editing one block on its own, outside any workout.
part of 'workout_editor_screen.dart';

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
