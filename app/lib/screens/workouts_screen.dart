import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart' hide Block;

import '../api/api_client.dart';
import '../auth/auth.dart';
import '../activities/health_connect.dart';
import '../bands/bands.dart';
import '../editor/workout_editor_screen.dart' show deleteBlock;
import '../folders/folders.dart';
import '../history/history.dart' show historyProvider;
import '../models/workout.dart';
import '../progress/progress.dart';
import '../providers.dart';
import '../sessions/flow.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import '../theme.dart';
import '../theme_mode.dart';
import 'common.dart';
import 'workout_screen.dart' show changeWorkout;

enum _View { workouts, blocks }

/// Your workouts, or the blocks they're built from: a switch at the top.
class WorkoutsScreen extends ConsumerStatefulWidget {
  const WorkoutsScreen({super.key});

  @override
  ConsumerState<WorkoutsScreen> createState() => _WorkoutsScreenState();
}

class _WorkoutsScreenState extends ConsumerState<WorkoutsScreen> {
  _View _view = _View.workouts;

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(signedInEmailProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Workouts'),
        actions: [_AccountMenu(email)],
      ),
      floatingActionButton: switch (_view) {
        _View.workouts => FloatingActionButton.extended(
          onPressed: () => context.go('/workouts/new'),
          icon: const Icon(Icons.add),
          label: const Text('New workout'),
        ),
        _View.blocks => FloatingActionButton.extended(
          onPressed: () => context.go('/workouts/blocks/new'),
          icon: const Icon(Icons.add),
          label: const Text('New block'),
        ),
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SegmentedButton<_View>(
              segments: const [
                ButtonSegment(value: _View.workouts, label: Text('Workouts')),
                ButtonSegment(value: _View.blocks, label: Text('Blocks')),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _view = v.single),
            ),
          ),
          Expanded(
            child: switch (_view) {
              _View.workouts => const _WorkoutList(),
              _View.blocks => const _BlockList(),
            },
          ),
        ],
      ),
    );
  }
}

class _WorkoutList extends ConsumerWidget {
  const _WorkoutList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workouts = ref.watch(workoutsProvider);
    final unfinished = ref.watch(unfinishedSessionsProvider).value ?? [];
    return AsyncBody(
      value: workouts,
      onRetry: () => ref.invalidate(fetchedWorkoutsProvider),
      builder: (list) {
        if (list.isEmpty) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            children: const [
              Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No workouts yet. Tap New workout to build one.',
                  textAlign: TextAlign.center,
                ),
              ),
              _ArchivedSection(),
            ],
          );
        }
        // Each workout's blocks come from its cached session template, so
        // the cards fill in offline too.
        final templates = {
          for (final w in list)
            w.id: ref.watch(workoutTemplateProvider(w.id)).value,
        };
        // A block used by more than one workout is shared: editing it
        // changes all of them.
        final uses = <String, int>{};
        for (final t in templates.values) {
          for (final b in _blocks(t)) {
            final source = b['source_block_id'] as String?;
            if (source != null) uses[source] = (uses[source] ?? 0) + 1;
          }
        }
        final sessions = ref.watch(historyProvider).value?.sessions ?? [];
        DateTime? lastDone(WorkoutSummary w) {
          DateTime? last;
          for (final s in sessions) {
            // Editing a workout gives it a new version id; the name stays.
            if (s.workoutId != w.id && s.name != w.name) continue;
            if (last == null || s.startedAt.isAfter(last)) last = s.startedAt;
          }
          return last;
        }

        return RefreshIndicator(
          onRefresh: () {
            ref.invalidate(archivedWorkoutsProvider);
            // Without signal the saved list just stays.
            return ref
                .refresh(fetchedWorkoutsProvider.future)
                .then((_) {}, onError: (_) {});
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            children: [
              for (final session in unfinished)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ResumeCard(session),
                ),
              FolderSections<WorkoutSummary>(
                list: 'workouts',
                items: list,
                folderOf: (w) => w.folder,
                itemBuilder: (w) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _WorkoutCard(
                    workout: w,
                    blocks: _blocks(templates[w.id]),
                    uses: uses,
                    lastDone: lastDone(w),
                  ),
                ),
              ),
              const _ArchivedSection(),
            ],
          ),
        );
      },
    );
  }
}

/// Every block you've made, with what's in it and where it's used, so you
/// can see what there is before building a workout.
class _BlockList extends ConsumerWidget {
  const _BlockList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocks = ref.watch(blocksProvider);
    final unit = ref.watch(weightUnitProvider).value;
    return AsyncBody(
      value: blocks,
      onRetry: () => ref.invalidate(blocksProvider),
      builder: (list) => RefreshIndicator(
        onRefresh: () =>
            ref.refresh(blocksProvider.future).then((_) {}, onError: (_) {}),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          children: [
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No blocks yet. Tap New block to make one.',
                  textAlign: TextAlign.center,
                ),
              ),
            FolderSections<Block>(
              list: 'blocks',
              items: [for (final json in list) Block.fromJson(json)],
              folderOf: (b) => b.folder,
              itemBuilder: (b) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _BlockCard(b, unit: unit),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlockCard extends ConsumerWidget {
  const _BlockCard(this.block, {this.unit});

  final Block block;

  /// Your weight unit, for targets.
  final String? unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final muted = text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/workouts/blocks/${block.id}/edit'),
        // Like a workout card: long press to move or delete.
        onLongPress: () => _blockActions(context, ref, block),
        onSecondaryTap: () => _blockActions(context, ref, block),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(child: Text(block.name, style: text.titleLarge)),
                  Text('${block.flowLabel} × ${block.rounds}', style: muted),
                ],
              ),
              const SizedBox(height: 8),
              for (final e in block.exercises)
                Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(e.exerciseName, style: text.titleSmall),
                      ),
                      Text(
                        [
                          e.targetLabelIn(
                            unit,
                            bands: ref.watch(knownBandsProvider),
                          ),
                          if (e.sides == 'each_side') 'each side',
                        ].join(' · '),
                        style: muted,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    Icons.fitness_center,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      block.usedIn.isEmpty
                          ? 'Not in a workout'
                          : 'In ${block.usedIn.join(', ')}',
                      style: muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<Map<String, dynamic>> _blocks(Map<String, dynamic>? template) =>
    ((template?['blocks'] as List?) ?? const []).cast<Map<String, dynamic>>();

/// A workout: its blocks at a glance, and Start.
class _WorkoutCard extends ConsumerWidget {
  const _WorkoutCard({
    required this.workout,
    required this.blocks,
    required this.uses,
    this.lastDone,
  });

  final WorkoutSummary workout;

  /// From the cached session template; empty until it's loaded.
  final List<Map<String, dynamic>> blocks;

  /// How many workouts use each block, by source block id.
  final Map<String, int> uses;
  final DateTime? lastDone;

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    try {
      final session = await ref
          .read(sessionRepositoryProvider)
          .start(workout.id);
      ref.invalidate(unfinishedSessionsProvider);
      if (context.mounted) context.go('/session/${session.id}');
    } on CantStart catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final l10n = MaterialLocalizations.of(context);
    final exercises = blocks.fold<int>(
      0,
      (n, b) => n + ((b['exercises'] as List?)?.length ?? 0),
    );
    final meta = [
      if (blocks.isNotEmpty)
        '${blocks.length} ${blocks.length == 1 ? 'block' : 'blocks'}',
      if (exercises > 0)
        '$exercises ${exercises == 1 ? 'exercise' : 'exercises'}',
      if (lastDone != null)
        'last ${l10n.formatShortMonthDay(lastDone!.toLocal())}',
    ].join(' · ');
    final muted = text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final accent = scheme.brightness == Brightness.light
        ? DeadBugColors.accentText
        : scheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/workouts/${workout.id}'),
        // Long press on a phone, right-click on a laptop.
        onLongPress: () => _showActions(context, ref, workout),
        onSecondaryTap: () => _showActions(context, ref, workout),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(workout.name, style: text.titleLarge),
                        if (meta.isNotEmpty) Text(meta, style: muted),
                        if (workout.notes != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              workout.notes!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => _start(context, ref),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Start'),
                  ),
                ],
              ),
              if (blocks.isNotEmpty) const SizedBox(height: 8),
              for (final b in blocks)
                Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          b['name'] as String,
                          style: text.titleSmall,
                        ),
                      ),
                      if ((uses[b['source_block_id']] ?? 0) > 1)
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Tooltip(
                            message: 'Used in more than one workout',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.link, size: 16, color: accent),
                                const SizedBox(width: 4),
                                Text(
                                  'Shared',
                                  style: text.labelMedium?.copyWith(
                                    color: accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Text(
                        '${b['flow'] == 'circuit' ? 'Circuit' : 'Straight sets'}'
                        ' × ${b['rounds']}',
                        style: muted,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What a long press offers: archive (or unarchive) and delete.
Future<void> _showActions(
  BuildContext context,
  WidgetRef ref,
  WorkoutSummary workout, {
  bool archived = false,
}) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final error = Theme.of(context).colorScheme.error;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                workout.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (!archived)
              ListTile(
                leading: const Icon(Icons.drive_file_move_outline),
                title: const Text('Move to folder'),
                onTap: () => Navigator.pop(context, 'move'),
              ),
            ListTile(
              leading: Icon(
                archived ? Icons.unarchive_outlined : Icons.archive_outlined,
              ),
              title: Text(archived ? 'Unarchive' : 'Archive'),
              onTap: () =>
                  Navigator.pop(context, archived ? 'unarchive' : 'archive'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: error),
              title: Text('Delete', style: TextStyle(color: error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  if (action == 'move') {
    return _move(
      context,
      ref,
      path: '/workouts/${workout.id}/folder',
      current: workout.folder,
    );
  }
  await changeWorkout(context, ref, workout.id, workout.name, action);
}

/// What a long press on a block offers: move it, or delete it.
Future<void> _blockActions(
  BuildContext context,
  WidgetRef ref,
  Block block,
) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final error = Theme.of(context).colorScheme.error;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                block.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Move to folder'),
              onTap: () => Navigator.pop(context, 'move'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: error),
              title: Text('Delete', style: TextStyle(color: error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  if (action == 'move') {
    return _move(
      context,
      ref,
      path: '/blocks/${block.id}/folder',
      current: block.folder,
    );
  }
  await deleteBlock(
    context,
    ref,
    id: block.id,
    name: block.name,
    usedIn: block.usedIn,
  );
}

/// Ask for a folder, then file a workout or block in it.
Future<void> _move(
  BuildContext context,
  WidgetRef ref, {
  required String path,
  required Folder? current,
}) async {
  final choice = await pickFolder(context, ref, currentId: current?.id);
  if (choice == null || choice.folder?.id == current?.id || !context.mounted) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(apiClientProvider).put(path, {
      'folder_id': choice.folder?.id,
    });
    refreshFolders(ref);
  } on ApiException catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(e.statusCode == 0 ? 'No signal: not moved.' : e.message),
      ),
    );
  }
}

/// Archived workouts, folded away at the end of the list. Nothing shows
/// until they've loaded, or if there are none or there's no signal.
class _ArchivedSection extends ConsumerWidget {
  const _ArchivedSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final archived = ref.watch(archivedWorkoutsProvider).value ?? [];
    if (archived.isEmpty) return const SizedBox.shrink();
    return Theme(
      // No divider lines above and below when it's open.
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: const Icon(Icons.archive_outlined),
        title: Text('Archived (${archived.length})'),
        children: [
          for (final w in archived)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(w.name),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/workouts/${w.id}'),
              onLongPress: () => _showActions(context, ref, w, archived: true),
            ),
        ],
      ),
    );
  }
}

/// A workout that's running or paused on this phone.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard(this.session);

  final Session session;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final step = session.current;
    final status = [
      session.isRunning ? 'In progress' : 'Paused',
      if (step != null)
        '${step.block.name}, ${step.block.flow == 'circuit' ? 'round' : 'set'}'
            ' ${step.round} of ${step.block.rounds}',
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.primary,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/session/${session.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: scheme.onPrimary,
                child: Icon(Icons.play_arrow_rounded, color: scheme.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Resume ${session.name}',
                      style: text.titleMedium?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      status,
                      style: text.bodyMedium?.copyWith(color: scheme.onPrimary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Who's signed in, the theme, units, timer settings, Health Connect, and
/// signing out. Dev builds have no sign-in.
class _AccountMenu extends ConsumerWidget {
  const _AccountMenu(this.email);

  final String? email;

  static const _signOut = 'sign-out';
  static const _timers = 'timers';
  static const _bands = 'bands';
  static const _healthConnect = 'health-connect';

  /// Save the account's weight unit, on every device: weights are shown in
  /// it, and new ones start in it. Each weight keeps the unit it was
  /// entered in underneath.
  Future<void> _setUnit(
    BuildContext context,
    WidgetRef ref,
    String unit,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiClientProvider).patch('/me', {
        if (unit == 'mi' || unit == 'km')
          'default_distance_unit': unit
        else
          'default_weight_unit': unit,
      });
      ref
        ..invalidate(meProvider)
        ..invalidate(progressProvider)
        ..invalidate(exerciseProgressProvider);
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0
                ? 'No signal: change units once you\'re online.'
                : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final me = ref.watch(meProvider).value;
    final unit = me?['default_weight_unit'] as String?;
    final distance = me?['default_distance_unit'] as String?;
    final hc = ref.watch(healthConnectProvider);
    final connected = ref.watch(healthConnectConnectedProvider).value ?? false;
    return PopupMenuButton<String>(
      tooltip: email == null ? 'Settings' : 'Account',
      icon: Icon(
        email == null ? Icons.settings_outlined : Icons.account_circle_outlined,
      ),
      onSelected: (value) => switch (value) {
        _signOut => signOut(),
        _timers => context.push('/workouts/timers'),
        _bands => context.push('/bands'),
        'lb' || 'kg' || 'mi' || 'km' => _setUnit(context, ref, value),
        _healthConnect => connectHealthConnect(context, ref),
        _ =>
          ref
              .read(themeModeProvider.notifier)
              .set(ThemeMode.values.byName(value)),
      },
      itemBuilder: (context) => [
        if (email != null) ...[
          PopupMenuItem(enabled: false, child: Text('Signed in as $email')),
          const PopupMenuDivider(),
        ],
        const PopupMenuItem(enabled: false, child: Text('Theme')),
        for (final (option, label) in [
          (ThemeMode.system, 'System'),
          (ThemeMode.light, 'Light'),
          (ThemeMode.dark, 'Dark'),
        ])
          CheckedPopupMenuItem(
            value: option.name,
            checked: mode == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Weight units')),
        for (final (option, label) in [
          ('lb', 'Pounds (lb)'),
          ('kg', 'Kilograms (kg)'),
        ])
          CheckedPopupMenuItem(
            value: option,
            checked: unit == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Distance units')),
        for (final (option, label) in [
          ('mi', 'Miles (mi)'),
          ('km', 'Kilometres (km)'),
        ])
          CheckedPopupMenuItem(
            value: option,
            checked: distance == option,
            child: Text(label),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: _timers, child: Text('Timer settings')),
        const PopupMenuItem(value: _bands, child: Text('Bands')),
        if (hc.supported)
          CheckedPopupMenuItem(
            value: _healthConnect,
            checked: connected,
            child: Text(
              connected ? 'Health Connect connected' : 'Connect Health Connect',
            ),
          ),
        if (email != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: _signOut, child: Text('Sign out')),
        ],
      ],
    );
  }
}
