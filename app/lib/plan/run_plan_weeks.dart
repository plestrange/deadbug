// A running plan's weeks as cards, one row per day.
part of 'run_plan_screen.dart';

/// The menu on a week: insert one before it, clear it, take it off.
class _WeekMenu extends StatelessWidget {
  const _WeekMenu({
    required this.draft,
    required this.week,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int week;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final past = draft.weekPast(week);
    if (past) return const SizedBox(width: 40);
    return PopupMenuButton<String>(
      tooltip: 'Week ${week + 1}',
      onSelected: (a) => onWeekAction(week, a),
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 'insert',
          child: Text('Insert a week before'),
        ),
        const PopupMenuItem(value: 'clear', child: Text('Clear week')),
        if (!draft.weekStarted(week) && draft.weeks.length > 1)
          const PopupMenuItem(value: 'remove', child: Text('Remove week')),
      ],
    );
  }
}

/// What's on a day, e.g. "Run 30 min · Ride 45 min".
String dayText(List<Planned> items, String unit) =>
    items.map((p) => [p.name, ?p.target(unit)].join(' ')).join(' · ');

/// On the phone: a week as a card, a row per day.
class _WeekCard extends StatelessWidget {
  const _WeekCard({
    required this.draft,
    required this.week,
    required this.current,
    required this.unit,
    required this.onDay,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int week;
  final bool current;
  final String unit;
  final void Function(int week, int weekday) onDay;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final past = draft.weekPast(week);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      shape: current
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary, width: 1.5),
            )
          : null,
      child: Opacity(
        opacity: past ? 0.6 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Week ${week + 1}',
                            style: text.titleMedium,
                          ),
                          TextSpan(
                            text:
                                '  ${weekRange(draft.weekStart(week))}'
                                '${current ? ' · this week' : ''}',
                            style: text.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (weekTotals(draft.weeks[week], unit) case final totals
                      when totals.isNotEmpty)
                    Text(
                      totals.join(' · '),
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  _WeekMenu(
                    draft: draft,
                    week: week,
                    onWeekAction: onWeekAction,
                  ),
                ],
              ),
              for (var d = 0; d < 7; d++)
                _DayRow(
                  label: _days[d],
                  items: draft.weeks[week][d],
                  unit: unit,
                  locked: draft.locked(week, d),
                  onTap: () => onDay(week, d),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.label,
    required this.items,
    required this.unit,
    required this.locked,
    required this.onTap,
  });

  final String label;
  final List<Planned> items;
  final String unit;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final row = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: locked ? null : onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  label,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (items.isEmpty)
                Expanded(
                  child: Text(
                    locked ? '' : '—',
                    style: text.bodyMedium?.copyWith(color: scheme.outline),
                  ),
                )
              else
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      for (final p in items)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(kindIcon(p.kind), size: 18),
                            const SizedBox(width: 4),
                            Text(
                              p.target(unit) ?? p.name,
                              style: text.bodyLarge,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // Days already past stay as they were.
    return Opacity(opacity: locked ? 0.55 : 1, child: row);
  }
}
