import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/activity.dart';
import '../history/history.dart';
import '../providers.dart';
import '../screens/account_menu.dart';
import '../screens/common.dart';
import '../screens/workout_screen.dart' show startWorkout;
import '../sessions/session_repository.dart' show unfinishedSessionsProvider;
import '../theme.dart';
import 'plan.dart';
import 'plan_pickers.dart';
import 'plan_providers.dart';
import 'run_plan.dart';
import 'run_plan_screen.dart';

/// What's planned, today first, then each day after it for as far as you
/// scroll; anything missed in the last few days is offered at the top.
class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = ref.watch(scheduleProvider);
    final shown = ref.watch(shownHistoryProvider);
    final history = shown.value ?? History(const []);
    // Don't show today as not done before knowing what was done.
    final waiting = !shown.hasValue && !shown.hasError;
    final today = ref.watch(todayProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Plan'),
        actions: [
          IconButton(
            tooltip: 'Running plans',
            onPressed: () => context.go('/plan/running'),
            icon: const Icon(Icons.directions_run),
          ),
          TextButton.icon(
            onPressed: () => context.go('/plan/template'),
            icon: const Icon(Icons.event_repeat),
            label: const Text('Weekly plan'),
          ),
          const AccountMenu(),
        ],
      ),
      body: AsyncBody(
        value: waiting ? const AsyncLoading<Schedule>() : schedule,
        onRetry: () => ref.invalidate(scheduleProvider),
        builder: (s) {
          // An older copy may lack a run or workout done since, so nothing is
          // called missed until the server has answered; on a new day, until
          // it has answered again.
          final missed =
              !shown.hasValue || shown.isReloading || !history.upToDate
              ? const <PlanEntry>[]
              : missedToOffer(
                  s,
                  history,
                  today: today,
                  firstDayOfWeek: MaterialLocalizations.of(context)
                      .firstDayOfWeekIndex,
                );
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(historyProvider);
              await ref.read(scheduleProvider.notifier).refresh();
            },
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  // Days go on for as far as you scroll.
                  itemBuilder: (context, i) => switch (i) {
                    0 => Column(
                      children: [
                        if (!s.hasTemplate) const _SetUpWeek(),
                        _RunPlanStrip(schedule: s, today: today),
                        if (missed.isNotEmpty)
                          _MissedCard(missed: missed, today: today),
                      ],
                    ),
                    _ => _DaySection(
                      day: planDay(
                        s,
                        history,
                        addDays(today, i - 1),
                        today: today,
                      ),
                      today: today,
                      changed: s.changedByHand(addDays(today, i - 1)),
                    ),
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Save [changes], saying why if they couldn't be.
Future<void> _change(
  BuildContext context,
  WidgetRef ref,
  DayChanges changes,
) async {
  final error = await ref.read(scheduleProvider.notifier).change(changes);
  if (error != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

Schedule _schedule(WidgetRef ref) => ref.read(scheduleProvider).requireValue;

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// e.g. "Wednesday 2 Dec"
String _longDate(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

/// e.g. "Wed 2 Dec"
String _shortDate(DateTime d) =>
    '${_weekdays[d.weekday - 1].substring(0, 3)} ${d.day} ${_months[d.month - 1]}';

/// e.g. "today", "yesterday", "Monday", or "Mon 23 Nov" over a week ago.
String relativeDay(DateTime day, DateTime today) {
  final n = today.difference(day).inDays;
  return switch (n) {
    0 => 'today',
    1 => 'yesterday',
    -1 => 'tomorrow',
    > 1 && < 7 => _weekdays[day.weekday - 1],
    _ => _shortDate(day),
  };
}

class _SetUpWeek extends StatelessWidget {
  const _SetUpWeek();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Plan your week', style: text.titleMedium),
            const SizedBox(height: 4),
            const Text(
              'Set up a usual week, e.g. PT + Legs on Mondays and a run on '
              'Tuesdays, and it fills in the days ahead. Or add to any day '
              'with +.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => context.go('/plan/template'),
              icon: const Icon(Icons.event_repeat),
              label: const Text('Set up weekly plan'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The running plan on now, with "Insert a week"; or, in its last week or
/// once it's over, a nudge to set up the next one.
class _RunPlanStrip extends ConsumerWidget {
  const _RunPlanStrip({required this.schedule, required this.today});

  final Schedule schedule;
  final DateTime today;

  Future<void> _insertWeek(
    BuildContext context,
    WidgetRef ref,
    RunPlan plan,
  ) async {
    final draft = RunPlanDraft.edit(plan, today: today);
    final at = draft.currentWeek!;
    final copy = await askInsertWeek(context, at);
    if (copy == null || !context.mounted) return;
    draft.insertWeek(at, copyPrevious: copy);
    final error = await ref.read(scheduleProvider.notifier).saveRunPlan(draft);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error ??
                'Week ${at + 1} on moves back a week: ${plan.name} now ends '
                    '${_shortDate(addDays(draft.endsOn, -1))}.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final current = schedule.runPlanOn(today);
    final notice = runPlanNotice(schedule, today);
    final dismissed = ref.watch(noRunPlanDismissedProvider);
    if (current == null) {
      if (notice is! PlanEnded ||
          !dismissed.hasValue ||
          dismissed.value == notice.plan.id) {
        return const SizedBox.shrink();
      }
      return Card(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        color: scheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No running plan', style: text.titleSmall),
              Text(
                '${notice.plan.name} ended '
                '${_shortDate(notice.plan.lastDay)}, so no runs are planned.',
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    style: _compact,
                    onPressed: () => ref
                        .read(noRunPlanDismissedProvider.notifier)
                        .dismiss(notice.plan.id),
                    child: const Text('Dismiss'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonal(
                    style: _compact,
                    onPressed: () => newRunPlan(context, schedule),
                    child: const Text('Set up a plan'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final ending = notice is PlanEnding;
    final week = current.weekOf(today);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: ending ? scheme.surfaceContainerHigh : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.directions_run,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: current.name, style: text.titleSmall),
                        TextSpan(
                          text: '  Week ${week + 1} of ${current.weeks}',
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Running plan',
                  onSelected: (a) => switch (a) {
                    'edit' => context.go('/plan/running/${current.id}'),
                    'insert' => _insertWeek(context, ref, current),
                    _ => context.go('/plan/running'),
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit plan')),
                    PopupMenuItem(
                      value: 'insert',
                      child: Text('Lost a week? Insert a week'),
                    ),
                    PopupMenuItem(
                      value: 'all',
                      child: Text('All running plans'),
                    ),
                  ],
                ),
              ],
            ),
            if (ending)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ends ${today == current.lastDay ? 'today' : 'Sat'} · '
                        'no runs are planned after it',
                        style: text.bodyMedium,
                      ),
                    ),
                    FilledButton.tonal(
                      style: _compact,
                      onPressed: () => newRunPlan(context, schedule),
                      child: const Text('Set up next plan'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Missed in the last few days: do it today, or let it go.
class _MissedCard extends ConsumerWidget {
  const _MissedCard({required this.missed, required this.today});

  final List<PlanEntry> missed;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Missed', style: text.titleSmall),
            const SizedBox(height: 4),
            for (final e in missed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.item.planned.label(unit),
                            style: text.bodyLarge,
                          ),
                          Text(
                            _capitalised(relativeDay(e.day, today)),
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      style: _compact,
                      onPressed: () => _change(
                        context,
                        ref,
                        dismiss(_schedule(ref), e.day, e.index),
                      ),
                      child: const Text('Dismiss'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonal(
                      style: _compact,
                      onPressed: () => _change(
                        context,
                        ref,
                        doToday(_schedule(ref), e.day, e.index, today: today),
                      ),
                      child: const Text('Do today'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

final _compact = ButtonStyle(
  visualDensity: VisualDensity.compact,
  minimumSize: WidgetStatePropertyAll(Size(0, 40)),
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
);

String _capitalised(String s) => s[0].toUpperCase() + s.substring(1);

/// A day's heading, its items, and anything else done that day.
class _DaySection extends ConsumerWidget {
  const _DaySection({
    required this.day,
    required this.today,
    required this.changed,
  });

  final PlanDay day;
  final DateTime today;
  final bool changed;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final planned = await pickPlanned(context);
    if (planned == null || !context.mounted) return;
    await _change(context, ref, addItem(_schedule(ref), day.day, planned));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final isToday = day.day == today;
    final heading = switch (today.difference(day.day).inDays) {
      0 => 'Today',
      -1 => 'Tomorrow',
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      if (heading != null)
                        TextSpan(
                          text: '$heading  ',
                          style: text.titleMedium?.copyWith(
                            color: isToday ? scheme.primary : null,
                          ),
                        ),
                      TextSpan(
                        text: heading == null
                            ? _longDate(day.day)
                            : _shortDate(day.day),
                        style: heading == null
                            ? text.titleSmall
                            : text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              if (changed)
                PopupMenuButton<String>(
                  tooltip: 'Changed by hand',
                  icon: Icon(
                    Icons.edit_calendar_outlined,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'reset',
                      child: Text('Undo changes to this day'),
                    ),
                  ],
                  onSelected: (_) => _change(context, ref, {day.day: null}),
                ),
              IconButton(
                tooltip: 'Add to ${_shortDate(day.day)}',
                icon: const Icon(Icons.add),
                onPressed: () => _add(context, ref),
              ),
            ],
          ),
          if (day.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 8),
              child: Text(
                'Rest day',
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final e in day.entries) _ItemTile(entry: e, today: today),
          for (final s in day.extraSessions)
            _ExtraTile(
              name: s.name,
              detail: s.finishedAll
                  ? 'Done, not planned'
                  : '${(s.fractionDone * 100).floor()}% done, not planned',
              onTap: () => context.go('/history/${s.id}'),
            ),
          for (final a in day.extraActivities)
            _ExtraTile(
              name: a.name,
              detail: 'Done, not planned',
              onTap: () => context.go('/history/activities/${a.id}'),
            ),
        ],
      ),
    );
  }
}

class _ItemTile extends ConsumerWidget {
  const _ItemTile({required this.entry, required this.today});

  final PlanEntry entry;
  final DateTime today;

  PlanItem get item => entry.item;
  Planned get planned => entry.item.planned;

  bool get _startable =>
      planned.isWorkout &&
      !planned.workout!.archived &&
      planned.workout!.versionIds.isNotEmpty &&
      entry.day == today;

  /// Still to do today: the Start (or Resume) button.
  bool get _canStart => _startable && entry.state == ItemState.planned;

  /// Ended early today: done with it, but it can be done again from the menu.
  bool get _canStartAgain => _startable && entry.state == ItemState.partial;

  String? _detail(String unit) {
    final target = planned.target(unit);
    return switch (entry.state) {
      ItemState.done when entry.activity != null => [
        'Done',
        if (entry.activity!.distanceM case final m?)
          '${formatDistance(m, unit)} in ${formatDuration(entry.activity!.durationS)}'
        else
          formatDuration(entry.activity!.durationS),
      ].join(' · '),
      ItemState.done => 'Done',
      ItemState.partial => '${(entry.fraction * 100).floor()}% done',
      ItemState.missed => ['Missed', ?target].join(' · '),
      ItemState.skipped => 'Skipped',
      ItemState.moved => 'Moved to ${relativeDay(item.movedTo!, today)}',
      ItemState.planned => [
        ?target,
        if (item.movedFrom case final from?)
          'Moved from ${relativeDay(from, today)}',
        if (planned.workout?.archived ?? false) 'Archived',
      ].join(' · ').ifEmpty,
    };
  }

  void _open(BuildContext context) {
    if (entry.session case final s?) {
      context.go('/history/${s.id}');
    } else if (entry.activity case final a?) {
      context.go('/history/activities/${a.id}');
    } else if (planned.isWorkout && planned.workout!.versionIds.isNotEmpty) {
      context.go('/workouts/${planned.workout!.id}');
    }
  }

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    final skipped = entry.state == ItemState.skipped;
    final moved = entry.state == ItemState.moved;
    final oneOff = !item.fromPlan && item.movedFrom == null;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (planned.isWorkout && !moved && !skipped && _canStart)
              ListTile(
                leading: const Icon(Icons.play_arrow),
                title: const Text('Start'),
                onTap: () => Navigator.pop(context, 'start'),
              ),
            if (_canStartAgain)
              ListTile(
                leading: const Icon(Icons.replay),
                title: const Text('Start again'),
                onTap: () => Navigator.pop(context, 'start'),
              ),
            if (!moved)
              ListTile(
                leading: const Icon(Icons.event),
                title: const Text('Move to another day'),
                onTap: () => Navigator.pop(context, 'move'),
              ),
            if (moved)
              ListTile(
                leading: const Icon(Icons.undo),
                title: Text('Bring back to ${_shortDate(entry.day)}'),
                onTap: () => Navigator.pop(context, 'unmove'),
              ),
            if (!planned.isWorkout && !moved)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Change target'),
                onTap: () => Navigator.pop(context, 'target'),
              ),
            if (!moved && !oneOff)
              ListTile(
                leading: Icon(skipped ? Icons.undo : Icons.block),
                title: Text(skipped ? 'Don\'t skip' : 'Skip'),
                onTap: () => Navigator.pop(context, 'skip'),
              ),
            if (oneOff || item.movedFrom != null)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(
                  item.movedFrom != null
                      ? 'Send back to ${relativeDay(item.movedFrom!, today)}'
                      : 'Remove',
                ),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    final s = _schedule(ref);
    switch (action) {
      case 'start':
        await startWorkout(context, ref, planned.workout!.id);
      case 'move':
        final to = await showDatePicker(
          context: context,
          initialDate: entry.day.isBefore(today) ? today : entry.day,
          firstDate: today,
          lastDate: addDays(today, 365),
          helpText: 'Move ${planned.name} to',
        );
        if (to != null && context.mounted) {
          await _change(context, ref, moveItem(s, entry.day, entry.index, to));
        }
      case 'unmove':
        await _change(context, ref, undoMove(s, entry.day, entry.index));
      case 'target':
        final changed = await askTarget(
          context,
          planned.kind,
          current: planned,
        );
        if (changed != null && context.mounted) {
          await _change(
            context,
            ref,
            setPlanned(s, entry.day, entry.index, changed),
          );
        }
      case 'skip':
        await _change(
          context,
          ref,
          setSkipped(s, entry.day, entry.index, skipped: !skipped),
        );
      case 'remove':
        await _change(context, ref, removeItem(s, entry.day, entry.index));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final early =
        Theme.of(context).extension<PhaseColors>()?.endedEarly ??
        DeadBugColors.endedEarly;
    final inactive =
        entry.state == ItemState.skipped || entry.state == ItemState.moved;
    final detail = _detail(unit);
    final icon = switch (planned.kind) {
      PlanKind.workout => Icons.fitness_center,
      PlanKind.running => Icons.directions_run,
      PlanKind.cycling => Icons.directions_bike,
    };
    final done = entry.state == ItemState.done;
    // A paused one carries on rather than starting again.
    final paused = _canStart
        ? ref
              .watch(unfinishedSessionsProvider)
              .value
              ?.where((u) => planned.workout!.matches(u.workoutId))
              .firstOrNull
        : null;
    return Opacity(
      opacity: inactive ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8, right: 8),
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(context),
            onLongPress: () => _actions(context, ref),
            onSecondaryTap: () => _actions(context, ref),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                child: Row(
                  children: [
                    Semantics(
                      label: switch (entry.state) {
                        ItemState.done => 'Done',
                        ItemState.partial =>
                          '${(entry.fraction * 100).floor()}% done',
                        _ => null,
                      },
                      child: SizedBox.square(
                        dimension: 44,
                        child: CustomPaint(
                          painter: RingPainter(
                            entry.fraction,
                            color: done ? scheme.primary : early,
                            track: entry.state == ItemState.missed
                                ? scheme.error.withValues(alpha: 0.5)
                                : scheme.outlineVariant,
                          ),
                          child: Center(
                            child: done
                                ? Icon(Icons.check, color: scheme.primary)
                                : Icon(
                                    icon,
                                    size: 20,
                                    color: scheme.onSurfaceVariant,
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            planned.name,
                            style: text.titleMedium?.copyWith(
                              decoration: inactive
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          if (detail != null)
                            Text(
                              detail,
                              style: text.bodyMedium?.copyWith(
                                color: entry.state == ItemState.missed
                                    ? scheme.error
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_canStart)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilledButton.icon(
                          onPressed: () => paused != null
                              ? context.go('/session/${paused.id}')
                              : startWorkout(context, ref, planned.workout!.id),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(paused != null ? 'Resume' : 'Start'),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: 'More',
                        icon: const Icon(Icons.more_vert),
                        onPressed: () => _actions(context, ref),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Something done that day that wasn't planned.
class _ExtraTile extends StatelessWidget {
  const _ExtraTile({
    required this.name,
    required this.detail,
    required this.onTap,
  });

  final String name;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 44,
                child: Icon(Icons.check_circle_outline, color: scheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: text.titleSmall),
                    Text(
                      detail,
                      style: text.bodySmall?.copyWith(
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
    );
  }
}

extension on String {
  /// null for an empty string.
  String? get ifEmpty => isEmpty ? null : this;
}
