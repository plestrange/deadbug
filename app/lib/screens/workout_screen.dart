import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/exercise.dart';
import '../models/workout.dart';
import '../providers.dart';
import '../sessions/session_repository.dart';
import 'common.dart';

class WorkoutScreen extends ConsumerWidget {
  const WorkoutScreen({super.key, required this.id});

  final String id;

  Future<void> _start(BuildContext context, WidgetRef ref) =>
      _startWorkout(context, ref, id);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workout = ref.watch(workoutProvider(id));
    return Scaffold(
      floatingActionButton: (workout.value?.isCurrent ?? false)
          ? FloatingActionButton.extended(
              onPressed: () => _start(context, ref),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start workout'),
            )
          : null,
      appBar: AppBar(
        title: Text(workout.value?.name ?? ''),
        actions: [
          if (workout.value?.isCurrent ?? false)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => context.go('/workouts/$id/edit'),
            ),
        ],
      ),
      body: AsyncBody(
        value: workout,
        onRetry: () => ref.invalidate(workoutProvider(id)),
        builder: (w) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!w.isCurrent)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.history),
                  title: Text('An older version of this workout'),
                ),
              ),
            if (w.notes != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(w.notes!),
              ),
            for (final p in w.placements) _BlockCard(placement: p),
          ],
        ),
      ),
    );
  }
}

Future<void> _startWorkout(
  BuildContext context,
  WidgetRef ref,
  String workoutId,
) async {
  try {
    final session = await ref.read(sessionRepositoryProvider).start(workoutId);
    ref.invalidate(unfinishedSessionsProvider);
    if (context.mounted) context.go('/session/${session.id}');
  } on CantStart catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

class _BlockCard extends StatelessWidget {
  const _BlockCard({required this.placement});

  final Placement placement;

  @override
  Widget build(BuildContext context) {
    final block = placement.block;
    final text = Theme.of(context).textTheme;
    final others = block.usedIn.length - 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(block.name, style: text.titleMedium),
              subtitle: Text(
                '${block.flowLabel} · ${placement.rounds} '
                '${placement.rounds == 1 ? 'round' : 'rounds'}'
                '${others > 0 ? ' · also in $others other workout${others == 1 ? '' : 's'}' : ''}',
              ),
            ),
            for (final e in block.exercises)
              ListTile(
                dense: true,
                leading: const Icon(Icons.fitness_center, size: 20),
                title: Text(e.exerciseName),
                subtitle: Text(
                  [
                    e.targetLabel,
                    if (e.sides != 'both_together') sidesLabel(e.sides),
                    if (e.notes != null) e.notes!,
                  ].join(' · '),
                ),
                onTap: () => context.go('/exercises/${e.exerciseId}'),
              ),
          ],
        ),
      ),
    );
  }
}
