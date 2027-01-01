import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../bands/bands.dart';
import '../models/exercise.dart';
import '../progress/progress.dart';
import '../progress/progress_screen.dart' show Sparkline;
import '../providers.dart';
import 'account_menu.dart';
import 'common.dart';

/// A filter chip: everything, what you've logged, your own, or a muscle.
sealed class _Filter {
  const _Filter();
}

class _All extends _Filter {
  const _All();
}

class _Logged extends _Filter {
  const _Logged();
}

class _Mine extends _Filter {
  const _Mine();
}

class _Muscle extends _Filter {
  const _Muscle(this.name);
  final String name;

  @override
  bool operator ==(Object other) => other is _Muscle && other.name == name;

  @override
  int get hashCode => name.hashCode;
}

class ExercisesScreen extends ConsumerStatefulWidget {
  const ExercisesScreen({super.key});

  @override
  ConsumerState<ExercisesScreen> createState() => _ExercisesScreenState();
}

class _ExercisesScreenState extends ConsumerState<ExercisesScreen> {
  String _search = '';
  _Filter _filter = const _All();

  /// Every muscle in the list, alphabetically, for the chips.
  static List<String> _musclesIn(List<Exercise> list) => {
    for (final e in list)
      for (final m in e.muscles)
        if (m.isNotEmpty) m,
  }.toList()..sort();

  @override
  Widget build(BuildContext context) {
    final exercises = ref.watch(exercisesProvider(_search));
    // Best and trend for what you've logged; none without signal.
    final progress = {
      for (final p in ref.watch(progressProvider).value ?? <ExerciseProgress>[])
        p.exerciseId: p,
    };
    // The chips come from the whole library, not from what a search found, so
    // they stay put and a selected one never goes missing.
    final library = ref.watch(exercisesProvider('')).value ?? const [];
    final filters = <(_Filter, String)>[
      (const _All(), 'All'),
      if (progress.isNotEmpty) (const _Logged(), 'Logged'),
      if (library.any((e) => e.custom)) (const _Mine(), 'Mine'),
      for (final m in _musclesIn(library))
        (_Muscle(m), m[0].toUpperCase() + m.substring(1)),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Exercises'),
        actions: const [AccountMenu()],
      ),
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
          if (library.isNotEmpty)
            SizedBox(
              height: 48,
              // On the web a mouse doesn't drag lists unless told to, and the
              // muscles don't all fit.
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final (filter, label) in filters)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          showCheckmark: false,
                          // The fixed filters are const, so == is
                          // identity; muscles compare by name.
                          selected: _filter == filter,
                          onSelected: (_) => setState(() => _filter = filter),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: AsyncBody(
              value: exercises,
              onRetry: () => ref
                ..invalidate(fetchedExercisesProvider)
                ..invalidate(exercisesProvider(_search)),
              builder: (list) {
                final shown = [
                  for (final e in list)
                    if (switch (_filter) {
                      _All() => true,
                      _Logged() => progress.containsKey(e.id),
                      _Mine() => e.custom,
                      _Muscle(:final name) => e.muscles.contains(name),
                    })
                      e,
                ];
                return shown.isEmpty
                    ? const Center(child: Text('No exercises found'))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: shown.length,
                        itemBuilder: (context, i) => _ExerciseCard(
                          shown[i],
                          progress: progress[shown[i].id],
                        ),
                      );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// An exercise: what it tracks, and your best and trend once you've done it.
class _ExerciseCard extends ConsumerWidget {
  const _ExerciseCard(this.exercise, {this.progress});

  final Exercise exercise;
  final ExerciseProgress? progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(knownBandsProvider);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final p = progress;
    final meta = [
      exercise.metricsLabel,
      if (exercise.defaultSides != 'both_together')
        sidesLabel(exercise.defaultSides),
      ?exercise.otherEquipment,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/exercises/${exercise.id}'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              exercise.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleMedium,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SourceBadge(exercise),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (p != null) ...[
                  const SizedBox(width: 12),
                  Semantics(
                    label:
                        'Best ${p.bestLabel(bands)}, '
                        '${switch (p.trend) {
                          Trend.up => 'up from last time',
                          Trend.down => 'down from last time',
                          Trend.flat => 'same as last time',
                        }}',
                    excludeSemantics: true,
                    child: SizedBox(
                      width: 80,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            p.measure == 'band'
                                ? bands.label(p.bestPoint.bandId)
                                : p.format(p.best),
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(width: 72, height: 22, child: Sparkline(p)),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
