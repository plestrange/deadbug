import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/activity.dart';
import '../activities/health_connect.dart';
import '../api/api_client.dart';
import '../cardio/cardio.dart' show formatTotalTime;
import '../cardio/cardio_screen.dart' show CardioTotals;
import '../providers.dart';
import '../screens/account_menu.dart';
import '../screens/common.dart';
import '../theme.dart';
import 'history.dart';
import 'log_past_dialog.dart';
import 'past_session_screen.dart';

/// Wide enough to show a day's workouts beside the calendar.
const _wideWidth = 840.0;

/// Room below a list so the Add button doesn't cover its end.
const _belowButton = EdgeInsets.only(bottom: 88);

/// The views History offers.
enum HistoryView { list, calendar, totals }

/// Finished workouts and runs, as a list by week (the phone default), a
/// month calendar (the laptop default), or weekly run and ride totals.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key, this.today});

  /// For tests; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  /// null = pick by screen width.
  HistoryView? _view;
  DateTime get _today => dayOf(widget.today ?? ref.read(todayProvider));
  late DateTime _month = DateTime(_today.year, _today.month);
  late DateTime _day = _today;

  /// Add something done in the past: a workout, or a run or ride.
  Future<void> _add() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.fitness_center),
              title: const Text('Past workout'),
              subtitle: const Text(
                'One of your workouts, every set at its target',
              ),
              onTap: () => Navigator.pop(context, 'workout'),
            ),
            ListTile(
              leading: const Icon(Icons.directions_run),
              title: const Text('Run or ride'),
              subtitle: const Text(
                'Done without the watch, or missing from Health Connect',
              ),
              onTap: () => Navigator.pop(context, 'activity'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'workout':
        await _logPast();
      case 'activity':
        context.go('/history/activities/new');
    }
  }

  Future<void> _logPast() async {
    final session = await logPastWorkout(context, now: widget.today);
    if (session == null || !mounted) return;
    final day = dayOf(session.startedAt);
    setState(() {
      _day = day;
      _month = DateTime(day.year, day.month);
    });
    final l10n = MaterialLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Logged ${session.name} on ${l10n.formatMediumDate(day)}',
        ),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => context.go('/history/${session.id}'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(shownHistoryProvider);
    ref.listen(todayProvider, (before, today) {
      if (widget.today != null) return;
      setState(() {
        // If today was picked in the calendar, it still is.
        if (_day != before) return;
        _day = today;
        _month = DateTime(today.year, today.month);
      });
    });
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wideWidth;
        final view = _view ?? (wide ? HistoryView.calendar : HistoryView.list);
        return Scaffold(
          appBar: AppBar(
            title: const Text('History'),
            actions: const [AccountMenu()],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SegmentedButton<HistoryView>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: HistoryView.list,
                      icon: Icon(Icons.view_list),
                      label: Text('List'),
                    ),
                    ButtonSegment(
                      value: HistoryView.calendar,
                      icon: Icon(Icons.calendar_month),
                      label: Text('Calendar'),
                    ),
                    ButtonSegment(
                      value: HistoryView.totals,
                      icon: Icon(Icons.bar_chart),
                      label: Text('Totals'),
                    ),
                  ],
                  selected: {view},
                  onSelectionChanged: (v) => setState(() => _view = v.single),
                ),
              ),
              Expanded(
                child: view == HistoryView.totals
                    ? CardioTotals(today: widget.today)
                    : AsyncBody(
                        value: history,
                        onRetry: () => ref.invalidate(historyProvider),
                        builder: (h) => Column(
                          children: [
                            if (h.offline) const _OfflineNotice(),
                            Expanded(
                              child: view == HistoryView.calendar
                                  ? _CalendarView(
                                      history: h,
                                      today: _today,
                                      month: _month,
                                      day: _day,
                                      wide: wide,
                                      onMonth: (m) =>
                                          setState(() => _month = m),
                                      onDay: (d) => setState(() => _day = d),
                                    )
                                  : _WeekList(history: h, today: _today),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OfflineNotice extends StatelessWidget {
  const _OfflineNotice();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: const Text(
      'Can\'t reach the server: showing what\'s saved on this phone.',
    ),
  );
}

/// Imports any new runs first, so pulling down picks them up.
Future<History> _refresh(WidgetRef ref) async {
  await tryImportActivities(
    ref.read(apiClientProvider),
    ref.read(healthConnectProvider),
  );
  return ref.refresh(historyProvider.future);
}

/// Workouts and imported runs together, newest first.
List<Object> _entries(History h) =>
    <Object>[...h.sessions, ...h.activities]
      ..sort((a, b) => _startOf(b).compareTo(_startOf(a)));

DateTime _startOf(Object entry) => switch (entry) {
  SessionSummary s => s.startedAt,
  ActivitySummary a => a.startedAt,
  _ => throw ArgumentError(entry),
};

Widget _tileFor(Object entry) => switch (entry) {
  SessionSummary s => _SessionTile(s),
  ActivitySummary a => _ActivityTile(a),
  _ => throw ArgumentError(entry),
};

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

/// A run or ride: big distance, time and pace beside the date.
class _ActivityTile extends ConsumerWidget {
  const _ActivityTile(this.activity);

  final ActivitySummary activity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final a = activity;
    final local = a.startedAt.toLocal();
    final speed = rate(a.sport, a.durationS, a.distanceM, unit);
    Widget stat(String value, String label) => Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: text.titleMedium?.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.go('/history/activities/${a.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                _DateBadge(
                  local,
                  icon: a.running
                      ? Icons.directions_run
                      : Icons.directions_bike,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.name, style: text.titleMedium),
                      const SizedBox(height: 4),
                      Wrap(
                        children: [
                          stat(
                            a.distanceM == null
                                ? '–'
                                : formatDistance(a.distanceM!, unit),
                            'Distance',
                          ),
                          stat(formatDuration(a.durationS), 'Time'),
                          stat(speed.value, speed.label),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The day, filled in soft green, with the sport in a badge: no ring, since
/// there's no plan to finish.
class _DateBadge extends StatelessWidget {
  const _DateBadge(this.local, {required this.icon});

  final DateTime local;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 52,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _SessionTile._weekdays[local.weekday - 1].toUpperCase(),
                    style: text.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    '${local.day}',
                    style: text.titleMedium?.copyWith(
                      height: 1.1,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 2),
              ),
              child: Icon(icon, size: 13, color: scheme.onPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile(this.session);

  final SessionSummary session;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final pending =
        Theme.of(context).extension<PhaseColors>()?.pendingUpload ??
        DeadBugColors.pendingUpload;
    final early =
        Theme.of(context).extension<PhaseColors>()?.endedEarly ??
        DeadBugColors.endedEarly;
    final local = session.startedAt.toLocal();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.go('/history/${session.id}'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Row(
                children: [
                  Semantics(
                    label: session.finishedAll
                        ? 'Finished'
                        : '${(session.fractionDone * 100).floor()}% done',
                    child: SizedBox.square(
                      dimension: 52,
                      child: CustomPaint(
                        painter: RingPainter(
                          session.fractionDone,
                          color: session.finishedAll ? scheme.primary : early,
                          track: scheme.outlineVariant,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _weekdays[local.weekday - 1].toUpperCase(),
                              style: text.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                                height: 1.1,
                              ),
                            ),
                            Text(
                              '${local.day}',
                              style: text.titleMedium?.copyWith(height: 1.1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(session.name, style: text.titleMedium),
                        Text(
                          session.detailLabel,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (session.pendingUpload)
                    Tooltip(
                      message: 'Not uploaded yet',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.cloud_upload_outlined,
                            size: 18,
                            color: pending,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Not uploaded',
                            style: text.labelMedium?.copyWith(color: pending),
                          ),
                        ],
                      ),
                    ),
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A calendar dot: solid for a finished workout, filled like a pie for one
/// ended early.
class _PiePainter extends CustomPainter {
  _PiePainter(this.fraction, this.color);

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fill = Paint()..color = color;
    if (fraction >= 1) {
      canvas.drawCircle(rect.center, size.width / 2, fill);
      return;
    }
    canvas.drawCircle(
      rect.center,
      size.width / 2 - 0.6,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawArc(rect, -pi / 2, 2 * pi * fraction, true, fill);
  }

  @override
  bool shouldRepaint(_PiePainter old) =>
      old.fraction != fraction || old.color != color;
}

/// A month grid with a dot on each workout day, and the chosen day's
/// workouts: beside the grid on a wide screen, below it otherwise.
class _CalendarView extends ConsumerWidget {
  const _CalendarView({
    required this.history,
    required this.today,
    required this.month,
    required this.day,
    required this.wide,
    required this.onMonth,
    required this.onDay,
  });

  final History history;
  final DateTime today;
  final DateTime month;
  final DateTime day;
  final bool wide;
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

    if (!wide) {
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 400,
          child: RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: ListView(children: [grid]),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: ListView(
            padding: _belowButton,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  dayLabel,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (onThisDay.isEmpty) none,
              for (final e in onThisDay)
                e is SessionSummary ? PastSessionPane(id: e.id) : _tileFor(e),
            ],
          ),
        ),
      ],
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
