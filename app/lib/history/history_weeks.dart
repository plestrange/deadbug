// History as a list of weeks, each with its summary.
part of 'history_screen.dart';

/// Newest first, under a heading per week.
class _WeekList extends ConsumerWidget {
  const _WeekList({required this.history, required this.today});

  final History history;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = MaterialLocalizations.of(context);
    final entries = _entries(history);
    final weeks = <DateTime, List<Object>>{};
    for (final e in entries) {
      weeks
          .putIfAbsent(weekOf(_startOf(e), l10n.firstDayOfWeekIndex), () => [])
          .add(e);
    }
    final thisWeek = weekOf(today, l10n.firstDayOfWeekIndex);
    final lastWeek = DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7);
    String heading(DateTime week) => switch (week) {
      _ when week == thisWeek => 'This week',
      _ when week == lastWeek => 'Last week',
      _ when week.year == today.year =>
        'Week of ${l10n.formatShortMonthDay(week)}',
      _ => 'Week of ${l10n.formatShortDate(week)}',
    };

    return RefreshIndicator(
      onRefresh: () => _refresh(ref),
      child: entries.isEmpty
          ? ListView(
              padding: _belowButton,
              children: const [
                Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No finished workouts yet. They appear here when you '
                    'finish one.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            )
          : ListView(
              padding: _belowButton,
              children: [
                _WeekSummary(
                  weeks[thisWeek] ?? const [],
                  // Once you've a run or ride, its row stays, even at zero.
                  sports: {for (final a in history.activities) a.sport},
                ),
                for (final MapEntry(key: week, value: list)
                    in weeks.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
                    child: Text(
                      '${heading(week)} · ${list.length} '
                      '${list.length == 1 ? 'workout' : 'workouts'}',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (final e in list) _tileFor(e),
                ],
              ],
            ),
    );
  }
}

/// This week's workouts and cardio time, and your running and riding: no
/// streaks, just what you did.
class _WeekSummary extends ConsumerWidget {
  const _WeekSummary(this.entries, {required this.sports});

  final List<Object> entries;

  /// Every sport you've ever imported; each of running and cycling gets a row.
  final Set<String> sports;

  static const _rows = [
    (
      sport: 'running',
      title: 'Running',
      count: 'Runs',
      icon: Icons.directions_run,
    ),
    (
      sport: 'cycling',
      title: 'Riding',
      count: 'Rides',
      icon: Icons.directions_bike,
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    var seconds = 0;
    for (final e in entries) {
      seconds += switch (e) {
        SessionSummary s when s.cardio => s.duration?.inSeconds ?? 0,
        ActivitySummary a => a.durationS,
        _ => 0,
      };
    }
    final time = formatTotalTime(seconds);
    Widget stat(
      String value,
      String label, {
      Color? color,
      bool small = false,
    }) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: small
                ? text.titleLarge?.copyWith(fontWeight: FontWeight.w800)
                : text.headlineSmall?.copyWith(color: color),
          ),
          Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  stat(
                    '${entries.length}',
                    'Workouts this week',
                    color: scheme.brightness == Brightness.light
                        ? DeadBugColors.accentText
                        : scheme.primary,
                  ),
                  stat(time, 'Cardio this week'),
                ],
              ),
              for (final row in _rows)
                if (sports.contains(row.sport)) ...[
                  const Divider(height: 24),
                  Row(
                    children: [
                      Icon(row.icon, size: 18, color: scheme.primary),
                      const SizedBox(width: 6),
                      Text(
                        row.title,
                        style: text.titleSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Builder(
                    builder: (context) {
                      final done = [
                        for (final e in entries)
                          if (e is ActivitySummary && e.sport == row.sport) e,
                      ];
                      final measured = done.where((a) => a.distanceM != null);
                      final meters = measured.fold<double>(
                        0,
                        (n, a) => n + a.distanceM!,
                      );
                      final speed = rate(
                        row.sport,
                        measured.fold<int>(0, (n, a) => n + a.durationS),
                        meters,
                        unit,
                      );
                      return Row(
                        children: [
                          stat(
                            done.isEmpty ? '–' : formatDistance(meters, unit),
                            'Distance',
                            small: true,
                          ),
                          stat('${done.length}', row.count, small: true),
                          stat(
                            speed.value,
                            'Avg ${speed.label.toLowerCase()}',
                            small: true,
                          ),
                        ],
                      );
                    },
                  ),
                ],
            ],
          ),
        ),
      ),
    );
  }
}
