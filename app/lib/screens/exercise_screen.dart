import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../progress/progress.dart';
import '../progress/progress_screen.dart' show Sparkline;
import '../providers.dart';
import 'common.dart';
import '../text_limits.dart';

/// A Google search for the exercise, for more than the instructions here. "exercise"
/// keeps names like Superman or Good morning on topic.
Uri searchUrl(String name) =>
    Uri.https('www.google.com', '/search', {'q': '$name exercise'});

Future<void> _lookUp(BuildContext context, Exercise ex) async {
  final opened = await launchUrl(
    searchUrl(ex.name),
    mode: LaunchMode.externalApplication,
  );
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Couldn't open the browser")));
  }
}

/// The library the built-in exercises come from, in the browser.
Future<void> _openSource(BuildContext context) async {
  final opened = await launchUrl(
    builtInSourceUrl,
    mode: LaunchMode.externalApplication,
  );
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Couldn't open the browser")));
  }
}

/// Copy any exercise, built-in or your own, into a new one of your own, then open
/// it for editing. The server names it "Name (copy)" if the name is taken.
Future<void> _copy(BuildContext context, WidgetRef ref, Exercise ex) async {
  try {
    final copy = await ref
        .read(apiClientProvider)
        .post('/exercises/${ex.id}/duplicate', {});
    ref.invalidate(fetchedExercisesProvider);
    ref.invalidate(exercisesProvider);
    if (context.mounted) context.go('/exercises/${copy['id']}/edit');
  } on ApiException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

class ExerciseScreen extends ConsumerWidget {
  const ExerciseScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercise = ref.watch(exerciseProvider(id));
    return Scaffold(
      appBar: AppBar(
        title: Text(exercise.value?.name ?? ''),
        actions: [
          if (exercise.value case final ex?) ...[
            if (ex.custom)
              IconButton(
                tooltip: 'Edit exercise',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => context.go('/exercises/${ex.id}/edit'),
              ),
            OutlinedButton.icon(
              onPressed: () => _copy(context, ref, ex),
              icon: const Icon(Icons.copy_outlined),
              label: const Text('Duplicate'),
            ),
          ],
        ],
      ),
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
                if (ex.otherEquipment case final equipment?)
                  Chip(label: Text(equipment)),
                for (final m in ex.muscles) Chip(label: Text(m)),
              ],
            ),
            if (!ex.custom)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => _openSource(context),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  iconAlignment: IconAlignment.end,
                  label: const Text('From $builtInSource'),
                ),
              ),
            const SizedBox(height: 16),
            _NoteCard(exercise: ex),
            const SizedBox(height: 8),
            _ProgressCard(exercise: ex),
            const SizedBox(height: 20),
            Text('How to', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (ex.instructions == null)
              const Text('No instructions yet.')
            else
              _Steps(ex.instructions!),
            for (final v in ex.versions)
              if (v.instructions case final steps?)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  title: Text(resistanceLabel(v.resistance)),
                  subtitle: Text('From ${v.name}'),
                  children: [_Steps(steps)],
                ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _lookUp(context, ex),
                icon: const Icon(Icons.search),
                label: const Text('Look it up on Google'),
              ),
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
          inputFormatters: textLimit,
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

/// Your best and trend for this exercise, opening its progress page.
class _ProgressCard extends ConsumerWidget {
  const _ProgressCard({required this.exercise});

  final Exercise exercise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final progress = ref
        .watch(progressProvider)
        .value
        ?.where((p) => p.exerciseId == exercise.id)
        .firstOrNull;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
        leading: const Icon(Icons.show_chart),
        title: const Text('My progress'),
        subtitle: progress == null
            ? null
            : Text('Best ${progress.bestLabel(ref.watch(knownBandsProvider))}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (progress != null)
              SizedBox(width: 72, height: 24, child: Sparkline(progress)),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
          ],
        ),
        titleTextStyle: text.titleMedium,
        onTap: () => context.go('/exercises/${exercise.id}/progress'),
      ),
    );
  }
}

/// Instructions, one numbered step per line.
class _Steps extends StatelessWidget {
  const _Steps(this.instructions);

  final String instructions;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, step) in instructions.split('\n').indexed)
            _Step(number: i + 1, text: step),
        ],
      ),
    ),
  );
}

/// One numbered step of the instructions.
class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final styles = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: scheme.secondaryContainer,
            child: Text(
              '$number',
              style: styles.labelMedium?.copyWith(
                color: scheme.onSecondaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: styles.bodyLarge)),
        ],
      ),
    );
  }
}
