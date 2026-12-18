// One planned item in a day, and the extra tile for something done but not planned.
part of 'plan_screen.dart';

class _ItemTile extends ConsumerWidget {
  const _ItemTile({required this.entry, required this.today});

  final PlanEntry entry;
  final DateTime today;

  PlanItem get item => entry.item;
  Planned get planned => entry.item.planned;

  bool get _startable =>
      planned.isWorkout &&
      !planned.workout!.archived &&
      planned.workout!.available &&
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
    } else if (planned.isWorkout && planned.workout!.available) {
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
                title: Text('Bring back to ${shortDate(entry.day)}'),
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
