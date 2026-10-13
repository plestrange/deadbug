import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../models/exercise.dart';
import '../names.dart';
import '../providers.dart';
import '../screens/common.dart';

/// Search the library and pick an exercise, or create a custom one by name.
Future<Exercise?> pickExercise(BuildContext context) => showDialog<Exercise>(
  context: context,
  builder: (context) => const _ExercisePicker(),
);

class _ExercisePicker extends ConsumerStatefulWidget {
  const _ExercisePicker();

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
      ref.invalidate(exercisesProvider);
      if (mounted) Navigator.pop(context, Exercise.fromJson(json));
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
    final results = ref.watch(exercisesProvider(_search));
    return AlertDialog(
      title: const Text('Add exercise'),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 480,
        height: 480,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search or type a new name',
              ),
              onChanged: (text) => setState(() => _search = text.trim()),
            ),
            Expanded(
              child: AsyncBody(
                value: results,
                onRetry: () => ref.invalidate(exercisesProvider(_search)),
                builder: (list) {
                  // Offer to create it unless the search already matches by name.
                  final key = exerciseNameKey(_search);
                  final exists = list.any(
                    (e) => e.custom && exerciseNameKey(e.name) == key,
                  );
                  return ListView(
                    children: [
                      if (key.isNotEmpty && !exists)
                        ListTile(
                          leading: const Icon(Icons.add),
                          title: Text('Create "$_search" as my exercise'),
                          enabled: !_creating,
                          onTap: _create,
                        ),
                      for (final e in list.take(100))
                        ListTile(
                          title: Text(e.name),
                          subtitle: Text(e.metricsLabel),
                          trailing: e.custom ? const Text('Mine') : null,
                          onTap: () => Navigator.pop(context, e),
                        ),
                    ],
                  );
                },
              ),
            ),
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
}

/// Pick one of your existing blocks. Returns the API's block JSON.
Future<Map<String, dynamic>?> pickBlock(
  BuildContext context,
) => showDialog<Map<String, dynamic>>(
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
                : ListView(
                    children: [
                      for (final b in list)
                        ListTile(
                          title: Text(b['name']),
                          subtitle: Text(
                            '${(b['exercises'] as List).length} exercises'
                            '${(b['used_in'] as List).isEmpty ? '' : ' · in ${(b['used_in'] as List).map((w) => w['name']).join(', ')}'}',
                          ),
                          onTap: () => Navigator.pop(context, b),
                        ),
                    ],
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
