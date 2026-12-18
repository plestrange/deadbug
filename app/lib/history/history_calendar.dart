// History as a month calendar.
part of 'history_screen.dart';

/// A month grid with a dot on each workout day, and the chosen day's
/// workouts below it.
class _CalendarView extends ConsumerWidget {
  const _CalendarView({
    required this.history,
    required this.today,
    required this.month,
    required this.day,
    required this.onMonth,
    required this.onDay,
  });

  final History history;
  final DateTime today;
  final DateTime month;
  final DateTime day;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final byDay = <DateTime, List<Object>>{};
    for (final e in _entries(history)) {
      byDay.putIfAbsent(dayOf(_startOf(e)), () => []).add(e);
    }
    final onThisDay = (byDay[day] ?? []).reversed.toList(); // earliest first
    final grid = Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: _MonthGrid(
          month: month,
          today: today,
          selected: day,
          done: byDay.map(
            (d, list) => MapEntry(d, [
              for (final e in list) e is SessionSummary ? e.fractionDone : 1.0,
            ]),
          ),
          onMonth: onMonth,
          onDay: onDay,
        ),
      ),
    );
    final dayLabel = MaterialLocalizations.of(context).formatFullDate(day);
    final none = Padding(
      padding: const EdgeInsets.all(24),
      child: Text('No workouts on $dayLabel.', textAlign: TextAlign.center),
    );

    return RefreshIndicator(
      onRefresh: () => _refresh(ref),
      child: ListView(
        padding: _belowButton,
        children: [
          grid,
          if (onThisDay.isEmpty) none,
          for (final e in onThisDay) _tileFor(e),
        ],
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.today,
    required this.selected,
    required this.done,
    required this.onMonth,
    required this.onDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;

  /// Each day's workouts: how much of each was done, from 0 to 1.
  final Map<DateTime, List<double>> done;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final first = l10n.firstDayOfWeekIndex;
    final blanks = (month.weekday % 7 - first) % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cells = <DateTime?>[
      for (var i = 0; i < blanks; i++) null,
      for (var d = 1; d <= daysInMonth; d++)
        DateTime(month.year, month.month, d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }

    Widget cell(DateTime? day) {
      if (day == null) return const Expanded(child: SizedBox(height: 52));
      final isSelected = day == selected;
      final workouts = done[day] ?? const [];
      return Expanded(
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onDay(day),
          child: SizedBox(
            height: 52,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected ? scheme.primary : null,
                    border: day == today && !isSelected
                        ? Border.all(color: scheme.primary)
                        : null,
                  ),
                  child: Text(
                    '${day.day}',
                    style: TextStyle(
                      color: isSelected ? scheme.onPrimary : null,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final fraction in workouts.take(3))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: SizedBox.square(
                          dimension: 8,
                          child: CustomPaint(
                            painter: _PiePainter(fraction, scheme.primary),
                          ),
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

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
              ),
              Expanded(
                child: Text(
                  l10n.formatMonthYear(month),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => onMonth(DateTime(month.year, month.month + 1)),
              ),
            ],
          ),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Text(
                    l10n.narrowWeekdays[(first + i) % 7],
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
            ],
          ),
          for (var row = 0; row < cells.length; row += 7)
            Row(
              children: [for (final d in cells.sublist(row, row + 7)) cell(d)],
            ),
        ],
      ),
    );
  }
}
