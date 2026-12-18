// A running plan as a grid of weeks by days, and the sheet for one day.
part of 'run_plan_screen.dart';

/// On wide screens: the whole plan as a grid, a row per week.
class _Grid extends StatelessWidget {
  const _Grid({
    required this.draft,
    required this.current,
    required this.unit,
    required this.onDay,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int? current;
  final String unit;
  final void Function(int week, int weekday) onDay;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final line = BorderSide(color: scheme.outlineVariant);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Table(
        columnWidths: const {0: FixedColumnWidth(150)},
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        border: TableBorder(horizontalInside: line, bottom: line, top: line),
        children: [
          TableRow(
            children: [
              const SizedBox(),
              for (final d in _days)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    d,
                    textAlign: TextAlign.center,
                    style: text.labelLarge,
                  ),
                ),
            ],
          ),
          for (var w = 0; w < draft.weeks.length; w++)
            TableRow(
              decoration: w == current
                  ? BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.35),
                    )
                  : null,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Week ${w + 1}', style: text.titleSmall),
                            Text(
                              weekRange(draft.weekStart(w)),
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            if (weekTotals(draft.weeks[w], unit)
                                case final totals when totals.isNotEmpty)
                              Text(
                                totals.join(' · '),
                                style: text.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                          ],
                        ),
                      ),
                      _WeekMenu(
                        draft: draft,
                        week: w,
                        onWeekAction: onWeekAction,
                      ),
                    ],
                  ),
                ),
                for (var d = 0; d < 7; d++)
                  _GridCell(
                    items: draft.weeks[w][d],
                    unit: unit,
                    locked: draft.locked(w, d),
                    onTap: () => onDay(w, d),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _GridCell extends StatelessWidget {
  const _GridCell({
    required this.items,
    required this.unit,
    required this.locked,
    required this.onTap,
  });

  final List<Planned> items;
  final String unit;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: locked ? 0.55 : 1,
      child: InkWell(
        onTap: locked ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Column(
              children: [
                for (final p in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(kindIcon(p.kind), size: 16),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            p.target(unit) ?? p.name,
                            style: text.bodyMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (items.isEmpty && !locked)
                  Icon(Icons.add, size: 18, color: scheme.outlineVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's runs and rides: change targets, take some off, add more.
class _DaySheet extends ConsumerStatefulWidget {
  const _DaySheet({required this.title, required this.items});

  final String title;
  final List<Planned> items;

  @override
  ConsumerState<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<_DaySheet> {
  late final _items = [...widget.items];

  Future<void> _add(PlanKind kind) async {
    final planned = await askTarget(context, kind);
    if (planned != null) setState(() => _items.add(planned));
  }

  Future<void> _change(int i) async {
    final planned = await askTarget(
      context,
      _items[i].kind,
      current: _items[i],
    );
    if (planned != null) setState(() => _items[i] = planned);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: text.titleMedium),
            const SizedBox(height: 8),
            if (_items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Nothing planned.'),
              ),
            for (final (i, p) in _items.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(kindIcon(p.kind)),
                title: Text(p.name),
                subtitle: Text(p.target(unit) ?? 'No target · tap to set one'),
                onTap: () => _change(i),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _items.removeAt(i)),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => _add(PlanKind.running),
                  icon: const Icon(Icons.directions_run),
                  label: const Text('Add run'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _add(PlanKind.cycling),
                  icon: const Icon(Icons.directions_bike),
                  label: const Text('Add ride'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _items),
                  child: const Text('Done'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
