import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../models/exercise.dart';
import '../models/workout.dart';
import '../providers.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import '../theme.dart';
import 'common.dart';

class WorkoutScreen extends ConsumerWidget {
  const WorkoutScreen({super.key, required this.id});

  final String id;

  Future<void> _start(BuildContext context, WidgetRef ref) =>
      startWorkout(context, ref, id);

  /// Archive or delete, then back to the list; or unarchive.
  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    Workout workout,
    String action,
  ) async {
    final done = await changeWorkout(context, ref, id, workout.name, action);
    if (done && action != 'unarchive' && context.mounted) {
      context.go('/workouts');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workout = ref.watch(shownWorkoutProvider(id));
    final unit = ref.watch(weightUnitProvider).value;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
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
            // Labelled, not just an icon, so it's easy to find.
            FilledButton.tonalIcon(
              onPressed: () => context.go('/workouts/$id/edit'),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit'),
            ),
          if (workout.value case final w? when w.isCurrent)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (action) => _change(context, ref, w, action),
              itemBuilder: (context) => [
                if (w.archivedAt == null)
                  const PopupMenuItem(value: 'archive', child: Text('Archive'))
                else
                  const PopupMenuItem(
                    value: 'unarchive',
                    child: Text('Unarchive'),
                  ),
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ],
      ),
      body: AsyncBody(
        value: workout,
        onRetry: () => ref.invalidate(workoutProvider(id)),
        builder: (w) {
          final exercises = w.placements.fold<int>(
            0,
            (n, p) => n + p.block.exercises.length,
          );
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                children: [
                  if (w.isCurrent && w.archivedAt != null)
                    const Card(
                      margin: EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: Icon(Icons.archive_outlined),
                        title: Text('Archived'),
                        subtitle: Text(
                          'Not in your Workouts list. Unarchive it from the '
                          'menu to bring it back.',
                        ),
                      ),
                    ),
                  if (!w.isCurrent)
                    const Card(
                      margin: EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: Icon(Icons.history),
                        title: Text('An older version of this workout'),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${w.placements.length} '
                          '${w.placements.length == 1 ? 'block' : 'blocks'}'
                          ' · $exercises '
                          '${exercises == 1 ? 'exercise' : 'exercises'}',
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (w.notes != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(w.notes!, style: text.bodyLarge),
                          ),
                      ],
                    ),
                  ),
                  for (final p in w.placements)
                    _BlockCard(placement: p, workoutName: w.name, unit: unit),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Archive, unarchive or delete a workout, asking first before deleting;
/// [action] is the API's path after the id ('archive', 'unarchive') or
/// 'delete'. True once it's done.
Future<bool> changeWorkout(
  BuildContext context,
  WidgetRef ref,
  String id,
  String name,
  String action,
) async {
  if (action == 'delete') {
    final unfinished = await unfinishedOf(ref, id, name);
    if (!context.mounted || !await _confirmDelete(context, name, unfinished)) {
      return false;
    }
  }
  if (!context.mounted) return false;
  final api = ref.read(apiClientProvider);
  // Kept, since the screen may be gone by the time the request finishes.
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (action == 'delete') {
      await api.delete('/workouts/$id');
    } else {
      await api.post('/workouts/$id/$action');
    }
  } on ApiException catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e.statusCode == 0
              ? 'No signal: try again once you\'re online.'
              : e.message,
        ),
      ),
    );
    return false;
  }
  container
    ..invalidate(fetchedWorkoutsProvider)
    ..invalidate(archivedWorkoutsProvider)
    ..invalidate(workoutProvider(id));
  if (action == 'unarchive') return true;
  messenger.showSnackBar(
    SnackBar(
      content: Text(action == 'delete' ? 'Deleted $name' : 'Archived $name'),
    ),
  );
  return true;
}

/// How many unfinished sessions on this phone are of the workout [id]: started
/// from it, or, as an edit makes a new version, with its [name] (null when
/// another workout has that name too, so it says nothing).
int unfinishedCount(Iterable<Session> unfinished, String id, String? name) =>
    unfinished
        .where((s) => s.workoutId == id || (name != null && s.name == name))
        .length;

/// [unfinishedCount] for the workout [id] called [name], from what this phone
/// has. Only for a warning, so 0 if anything goes wrong reading it.
Future<int> unfinishedOf(WidgetRef ref, String id, String name) async {
  try {
    final others = [
      for (final w in ref.read(fetchedWorkoutsProvider).value ?? const [])
        if (w['id'] != id) w['name'],
      for (final w in ref.read(archivedWorkoutsProvider).value ?? const [])
        if (w.id != id) w.name,
    ];
    return unfinishedCount(
      await ref.read(unfinishedSessionsProvider.future),
      id,
      others.contains(name) ? null : name,
    );
  } catch (_) {
    return 0;
  }
}

Future<bool> _confirmDelete(
  BuildContext context,
  String name,
  int unfinished,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text(
          [
            if (unfinished > 0) deleteUnfinishedNote(unfinished),
            'Your history keeps the times you did it. To hide it but keep '
                'it, archive it instead.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;

/// Start a workout and open it. Returns false, having said why, if it
/// couldn't start. If that takes a moment (a workout not yet on the phone,
/// with the API waking up), says "Starting…" until it's done, so it doesn't
/// look stuck. A second tap while one start is under way (before
/// "Starting…" covers the screen) just waits for that one.
Future<bool> startWorkout(
  BuildContext context,
  WidgetRef ref,
  String workoutId,
) async {
  if (_underWay case final started?) {
    await started;
    return false; // the first tap opens the workout
  }
  final start = _start(context, ref, workoutId);
  _underWay = start;
  try {
    return await start;
  } finally {
    _underWay = null;
  }
}

/// The start under way, if any.
Future<bool>? _underWay;

Future<bool> _start(
  BuildContext context,
  WidgetRef ref,
  String workoutId,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var waiting = true;
  var shown = false;
  final timer = Timer(startingDelay, () {
    if (!waiting || !context.mounted) return;
    shown = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => const _Starting(),
    );
  });
  Session session;
  try {
    session = await ref.read(sessionRepositoryProvider).start(workoutId);
  } on CantStart catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
    return false;
  } finally {
    waiting = false;
    timer.cancel();
    if (shown) navigator.pop();
  }
  ref.invalidate(unfinishedSessionsProvider);
  if (context.mounted) context.go('/session/${session.id}');
  return true;
}

/// How long a start can take before it says "Starting…".
const startingDelay = Duration(milliseconds: 300);

class _Starting extends StatelessWidget {
  const _Starting();

  @override
  Widget build(BuildContext context) => const PopScope(
    // Closed only when the start is done: Back would leave it running unseen.
    canPop: false,
    child: AlertDialog(
      content: Row(
        children: [
          SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          SizedBox(width: 20),
          Text('Starting…'),
        ],
      ),
    ),
  );
}

/// A block: its flow and rounds, where else it's used, and its exercises
/// with their targets.
class _BlockCard extends ConsumerWidget {
  const _BlockCard({
    required this.placement,
    required this.workoutName,
    this.unit,
  });

  final Placement placement;
  final String workoutName;

  /// Your weight unit, for targets.
  final String? unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final block = placement.block;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.brightness == Brightness.light
        ? DeadBugColors.accentText
        : scheme.primary;
    final others = [
      for (final name in block.usedIn)
        if (name != workoutName) name,
    ];
    final rounds = placement.rounds;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(child: Text(block.name, style: text.titleMedium)),
                  if (others.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.link, size: 16, color: accent),
                        const SizedBox(width: 4),
                        Text(
                          'Shared',
                          style: text.labelMedium?.copyWith(color: accent),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Text(
                [
                  block.flowLabel,
                  '$rounds ${block.flow == 'circuit' ? (rounds == 1 ? 'round' : 'rounds') : (rounds == 1 ? 'set each' : 'sets each')}',
                  if (others.isNotEmpty) 'also in ${others.join(', ')}',
                ].join(' · '),
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final (i, e) in block.exercises.indexed)
              InkWell(
                onTap: () => context.go('/exercises/${e.exerciseId}'),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: scheme.secondaryContainer,
                        child: Text(
                          '${i + 1}',
                          style: text.labelMedium?.copyWith(
                            color: scheme.onSecondaryContainer,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.exerciseName, style: text.titleSmall),
                            Text(
                              [
                                e.targetLabelIn(
                                  unit,
                                  bands: ref.watch(knownBandsProvider),
                                ),
                                if (e.sides != 'both_together')
                                  sidesLabel(e.sides),
                                if (e.notes != null) e.notes!,
                              ].join(' · '),
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the delete dialog says about [count] (at least 1) unfinished sessions.
String deleteUnfinishedNote(int count) => count == 1
    ? 'You have an unfinished session of it. It stays: you can still resume '
          'and finish it.'
    : 'You have $count unfinished sessions of it. They stay: you can still '
          'resume and finish them.';
