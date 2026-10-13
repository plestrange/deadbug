import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/exercise.dart';
import '../providers.dart';
import 'common.dart';

class ExercisesScreen extends ConsumerStatefulWidget {
  const ExercisesScreen({super.key});

  @override
  ConsumerState<ExercisesScreen> createState() => _ExercisesScreenState();
}

class _ExercisesScreenState extends ConsumerState<ExercisesScreen> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final exercises = ref.watch(exercisesProvider(_search));
    return Scaffold(
      appBar: AppBar(title: const Text('Exercises')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SearchBar(
              hintText: 'Search, e.g. dead bug',
              leading: const Icon(Icons.search),
              onChanged: (text) => setState(() => _search = text.trim()),
            ),
          ),
          Expanded(
            child: AsyncBody(
              value: exercises,
              onRetry: () => ref.invalidate(exercisesProvider(_search)),
              builder: (list) => list.isEmpty
                  ? const Center(child: Text('No exercises found'))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) => _ExerciseTile(list[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExerciseTile extends StatelessWidget {
  const _ExerciseTile(this.exercise);

  final Exercise exercise;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(exercise.name),
    subtitle: Text(
      [
        exercise.metricsLabel,
        if (exercise.equipment != null) exercise.equipment!,
      ].join(' · '),
    ),
    trailing: exercise.custom
        ? const Chip(label: Text('Mine'), visualDensity: VisualDensity.compact)
        : null,
    onTap: () => context.go('/exercises/${exercise.id}'),
  );
}
