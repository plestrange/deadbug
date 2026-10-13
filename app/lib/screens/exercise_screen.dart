import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../models/exercise.dart';
import '../providers.dart';
import 'common.dart';

class ExerciseScreen extends ConsumerWidget {
  const ExerciseScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercise = ref.watch(exerciseProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(exercise.value?.name ?? '')),
      body: AsyncBody(
        value: exercise,
        onRetry: () => ref.invalidate(exerciseProvider(id)),
        builder: (ex) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text(ex.metricsLabel)),
                Chip(label: Text(sidesLabel(ex.defaultSides))),
                if (ex.equipment != null) Chip(label: Text(ex.equipment!)),
                for (final m in ex.muscles) Chip(label: Text(m)),
              ],
            ),
            const SizedBox(height: 16),
            _NoteCard(exercise: ex),
            const SizedBox(height: 16),
            Text('How to', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (ex.instructions == null)
              const Text('No instructions yet.')
            else
              for (final (i, step) in ex.instructions!.split('\n').indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('${i + 1}. $step'),
                ),
          ],
        ),
      ),
    );
  }
}

/// Your personal note on the exercise, e.g. a cue from your physical therapist.
class _NoteCard extends ConsumerWidget {
  const _NoteCard({required this.exercise});

  final Exercise exercise;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: exercise.note);
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('My note'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'e.g. Keep low back flat',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (note == null) return;

    final api = ref.read(apiClientProvider);
    try {
      if (note.isEmpty) {
        await api.delete('/exercises/${exercise.id}/note');
      } else {
        await api.put('/exercises/${exercise.id}/note', {'note': note});
      }
      ref.invalidate(exerciseProvider(exercise.id));
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: ListTile(
      leading: const Icon(Icons.sticky_note_2_outlined),
      title: Text(exercise.note ?? 'Add a note'),
      subtitle: exercise.note == null
          ? const Text('Cues from your PT, things to watch')
          : null,
      trailing: const Icon(Icons.edit_outlined),
      onTap: () => _edit(context, ref),
    ),
  );
}
