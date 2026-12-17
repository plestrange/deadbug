import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../folders/folders.dart';
import '../models/exercise.dart';
import '../names.dart';
import '../providers.dart';
import '../screens/common.dart';
import '../text_limits.dart';

/// Search the library and pick an exercise, or create a custom one by name.
///
/// On a phone it slides up from the bottom, within thumb reach mid-workout;
/// on a wider screen it's a dialog. [note] says what picking will do, e.g.
/// that a swap is for today only. For a swap, [insteadOf] is the exercise being
/// replaced: the same movement on other equipment comes first.
Future<Exercise?> pickExercise(
  BuildContext context, {
  String title = 'Add exercise',
  String? note,
  String? insteadOf,
}) {
  final phone = MediaQuery.sizeOf(context).width < 600;
  final picker = _ExercisePicker(
    title: title,
    note: note,
    insteadOf: insteadOf,
    sheet: phone,
  );
  if (!phone) {
    return showDialog<Exercise>(context: context, builder: (_) => picker);
  }
  return showModalBottomSheet<Exercise>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => picker,
  );
}

class _ExercisePicker extends ConsumerStatefulWidget {
  const _ExercisePicker({
    required this.title,
    required this.sheet,
    this.note,
    this.insteadOf,
  });

  final String title;
  final String? note;
  final String? insteadOf;

  /// A bottom sheet (phone) rather than a dialog.
  final bool sheet;

  @override
  ConsumerState<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExercisePickerState extends ConsumerState<_ExercisePicker> {
  String _search = '';
  bool _creating = false;

  Future<void> _create() async {
    setState(() => _creating = true);
    final api = ref.read(apiClientProvider);
    try {
      final json = await api.post('/exercises', {'name': _search});
      ref.invalidate(fetchedExercisesProvider);
      ref.invalidate(exercisesProvider);
      if (mounted) {
        Navigator.pop(context, Exercise.fromJson(json as Map<String, dynamic>));
      }
    } on ApiException catch (e) {
      setState(() => _creating = false);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final results = ref.watch(exercisesProvider(_search));

    final search = TextField(
      inputFormatters: nameLimit,
      autofocus: true,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: 'Search or type a new name',
        filled: true,
        fillColor: widget.sheet ? scheme.surface : null,
        border: widget.sheet
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              )
            : null,
      ),
      onChanged: (text) => setState(() => _search = text.trim()),
    );

    final list = AsyncBody(
      value: results,
      onRetry: () => ref
        ..invalidate(fetchedExercisesProvider)
        ..invalidate(exercisesProvider(_search)),
      builder: (list) {
        // Offer to create it unless the search already matches by name.
        final key = exerciseNameKey(_search);
        final exists = list.any(
          (e) => e.custom && exerciseNameKey(e.name) == key,
        );
        final group = list
            .where((e) => e.id == widget.insteadOf)
            .firstOrNull
            ?.linkGroup;
        final linked = [
          if (_search.isEmpty && group != null)
            for (final e in list)
              if (e.linkGroup == group && e.id != widget.insteadOf) e,
        ];
        Widget heading(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text(
            label,
            style: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
          ),
        );
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            if (key.isNotEmpty && !exists)
              ListTile(
                leading: const Icon(Icons.add),
                title: Text('Create "$_search" as my exercise'),
                enabled: !_creating,
                onTap: _create,
              ),
            if (linked.isNotEmpty) heading('Same movement'),
            for (final (i, e) in linked.followedBy(list.take(100)).indexed) ...[
              if (linked.isNotEmpty && i == linked.length)
                heading('All exercises'),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(e.name, style: text.titleMedium),
                subtitle: Text(
                  [
                    e.metricsLabel,
                    if (e.defaultSides != 'both_together')
                      sidesLabel(e.defaultSides),
                    ?e.otherEquipment,
                  ].join(' · '),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (e.custom) const _MineTag(),
                    if (widget.sheet)
                      Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                  ],
                ),
                onTap: () => Navigator.pop(context, e),
              ),
            ],
          ],
        );
      },
    );

    final note = widget.note == null
        ? null
        : Text(
            widget.note!,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          );

    if (!widget.sheet) {
      return AlertDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title),
            if (note != null) ...[const SizedBox(height: 4), note],
          ],
        ),
        contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        content: SizedBox(
          width: 480,
          height: 480,
          child: Column(
            children: [
              search,
              const SizedBox(height: 8),
              Expanded(child: list),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      );
    }

    // Leave room for the keyboard, which opens with the search field.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(child: Text(widget.title, style: text.titleLarge)),
                  IconButton(
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: note,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: search,
            ),
            Expanded(child: list),
          ],
        ),
      ),
    );
  }
}

class _MineTag extends StatelessWidget {
  const _MineTag();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        'Mine',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Pick one of your existing blocks, grouped in folders as on the Blocks tab.
/// [folderId], the workout's folder, comes first and open. Returns the API's
/// block JSON.
Future<Map<String, dynamic>?> pickBlock(
  BuildContext context, {
  String? folderId,
}) => showDialog<Map<String, dynamic>>(
  context: context,
  builder: (context) => Consumer(
    builder: (context, ref, _) {
      final blocks = ref.watch(blocksProvider);
      return AlertDialog(
        title: const Text('Add one of my blocks'),
        content: SizedBox(
          width: 480,
          height: 400,
          child: AsyncBody(
            value: blocks,
            onRetry: () => ref.invalidate(blocksProvider),
            builder: (list) => list.isEmpty
                ? const Center(child: Text('No blocks yet'))
                : SingleChildScrollView(
                    child: FolderSections<Map<String, dynamic>>(
                      list: 'blocks',
                      items: list,
                      folderOf: (b) => Folder.maybe(b['folder']),
                      first: folderId,
                      manage: false,
                      itemBuilder: (b) => ListTile(
                        title: Text(b['name'] as String),
                        subtitle: Text(
                          '${(b['exercises'] as List).length} exercises'
                          '${(b['used_in'] as List).isEmpty ? '' : ' · in ${(b['used_in'] as List).map((w) => w['name']).join(', ')}'}',
                        ),
                        onTap: () => Navigator.pop(context, b),
                      ),
                    ),
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  ),
);
