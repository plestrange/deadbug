/// A running plan as a month calendar: each day's runs and rides on its
/// date, ticks on the ones done, and each week's total at the end of its
/// row. Rows run Sunday to Saturday, like the plan's weeks, so a row is a
/// week of the plan.
library;

import 'package:flutter/material.dart';

import 'plan.dart';
import 'run_plan.dart';
import 'run_plan_screen.dart' show kindIcon;

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _dayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

class RunPlanCalendar extends StatefulWidget {
  const RunPlanCalendar({
    super.key,
    required this.draft,
    required this.unit,
    required this.today,
    required this.done,
    required this.onDay,
    this.wide = false,
  });

  final RunPlanDraft draft;
  final String unit;
  final DateTime today;

  /// Which of a day's items are done, by index.
  final Set<int> Function(DateTime day, List<Planned> items) done;
  final void Function(int week, int weekday) onDay;

  /// Room for icons and units in every day.
  final bool wide;

  @override
  State<RunPlanCalendar> createState() => _RunPlanCalendarState();
}

class _RunPlanCalendarState extends State<RunPlanCalendar> {
  /// The first of the month shown.
  late DateTime _month = _clamp(
    DateTime(widget.today.year, widget.today.month),
  );

  DateTime get _firstMonth =>
      DateTime(widget.draft.startsOn.year, widget.draft.startsOn.month);

  DateTime get _lastMonth {
    final last = addDays(widget.draft.endsOn, -1);
    return DateTime(last.year, last.month);
  }

  DateTime _clamp(DateTime month) => month.isBefore(_firstMonth)
      ? _firstMonth
      : month.isAfter(_lastMonth)
      ? _lastMonth
      : month;

  @override
  void didUpdateWidget(RunPlanCalendar old) {
    super.didUpdateWidget(old);
    _month = _clamp(_month); // weeks taken off, or a new start
  }

  bool get _canGoBack => _month.isAfter(_firstMonth);
  bool get _canGoOn => _month.isBefore(_lastMonth);

  void _go(int by) =>
      setState(() => _month = _clamp(DateTime(_month.year, _month.month + by)));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final totalWidth = widget.wide ? 104.0 : 52.0;
    // Sunday-started rows covering the month.
    final firstDay = addDays(_month, -(_month.weekday % 7));
    final nextMonth = DateTime(_month.year, _month.month + 1);
    final rows = [
      for (var d = firstDay; d.isBefore(nextMonth); d = addDays(d, 7)) d,
    ];
    return GestureDetector(
      // Swipe between months.
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -200 && _canGoOn) _go(1);
        if (v > 200 && _canGoBack) _go(-1);
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: _canGoBack ? () => _go(-1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    '${_monthNames[_month.month - 1]} ${_month.year}',
                    textAlign: TextAlign.center,
                    style: text.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: _canGoOn ? () => _go(1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final d in _dayNames)
                  Expanded(
                    child: Text(
                      widget.wide ? d : d.substring(0, 1),
                      textAlign: TextAlign.center,
                      style: text.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                SizedBox(
                  width: totalWidth,
                  child: Text(
                    'Week',
                    textAlign: TextAlign.center,
                    style: text.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final sunday in rows)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var wd = 0; wd < 7; wd++)
                      Expanded(child: _day(context, addDays(sunday, wd))),
                    SizedBox(width: totalWidth, child: _total(context, sunday)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The plan's week and weekday for [date], or null outside the plan.
  (int, int)? _place(DateTime date) {
    final draft = widget.draft;
    if (date.isBefore(draft.startsOn) || !date.isBefore(draft.endsOn)) {
      return null;
    }
    final n = daysBetween(draft.startsOn, date);
    return (n ~/ 7, n % 7);
  }

  Widget _day(BuildContext context, DateTime date) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final place = _place(date);
    final inMonth = date.month == _month.month;
    final items = place == null
        ? const <Planned>[]
        : widget.draft.weeks[place.$1][place.$2];
    final locked = place != null && widget.draft.locked(place.$1, place.$2);
    final done = place != null && !date.isAfter(widget.today)
        ? widget.done(date, items)
        : const <int>{};
    final isToday = date == widget.today;
    final small = widget.wide ? text.bodyMedium : text.labelMedium;
    return Opacity(
      // Days outside the plan fade right back.
      opacity: place == null ? 0.35 : 1,
      child: Container(
        margin: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: isToday
              ? Border.all(color: scheme.primary, width: 2)
              : Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: place == null || locked
              ? null
              : () => widget.onDay(place.$1, place.$2),
          child: ConstrainedBox(
            // Days outside the plan just hold their date.
            constraints: BoxConstraints(
              minHeight: place == null ? 0 : (widget.wide ? 84 : 58),
            ),
            child: Padding(
              padding: EdgeInsets.all(widget.wide ? 6 : 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${date.day}',
                    style: text.labelSmall?.copyWith(
                      fontWeight: isToday ? FontWeight.w800 : null,
                      color: inMonth ? scheme.onSurface : scheme.outline,
                    ),
                  ),
                  const SizedBox(height: 2),
                  for (var i = 0; i < items.length; i++)
                    _item(context, items[i], done.contains(i), small),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One run or ride: "3.5" on the phone, "🏃 3.50 mi" with room. A done
  /// one gets a tick.
  Widget _item(BuildContext context, Planned p, bool done, TextStyle? style) {
    final scheme = Theme.of(context).colorScheme;
    final String? label;
    if (widget.wide) {
      label = p.target(widget.unit);
    } else if (p.targetDistanceM case final m?) {
      label = shortDistance(m, widget.unit);
    } else if (p.targetDurationS case final s?) {
      label = '${(s / 60).round()}m';
    } else {
      label = null;
    }
    // On the phone a run is just its number; anything else shows its icon.
    final icon = widget.wide || p.kind != PlanKind.running || label == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (done)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(
                Icons.check_circle,
                size: widget.wide ? 16 : 12,
                color: scheme.primary,
              ),
            ),
          if (icon)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(kindIcon(p.kind), size: widget.wide ? 16 : 12),
            ),
          if (label != null)
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: style?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: done ? scheme.primary : null,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The week's planned total, for a row that's a week of the plan.
  Widget _total(BuildContext context, DateTime sunday) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final place = _place(sunday);
    final totals = place == null
        ? const <String>[]
        : weekTotals(widget.draft.weeks[place.$1], widget.unit);
    return Container(
      margin: const EdgeInsets.all(1.5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      decoration: BoxDecoration(
        color: place == null ? null : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (i, t) in totals.indexed)
            // On the phone the run total stacks: "3.5" over "mi".
            if (i == 0 && !widget.wide && t.endsWith(' ${widget.unit}')) ...[
              Text(
                t.substring(0, t.length - widget.unit.length - 1),
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              Text(
                widget.unit,
                style: text.labelSmall?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ] else
              Text(
                t,
                textAlign: TextAlign.center,
                style: (i == 0 ? text.labelLarge : text.labelSmall)?.copyWith(
                  fontWeight: i == 0 ? FontWeight.w800 : null,
                  color: scheme.onSecondaryContainer,
                ),
              ),
        ],
      ),
    );
  }
}
