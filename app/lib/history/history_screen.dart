import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../screens/common.dart';
import '../theme.dart';
import 'history.dart';
import 'log_past_dialog.dart';
import 'past_session_screen.dart';

/// Wide enough to show a day's workouts beside the calendar.
const _wideWidth = 840.0;

/// Room below a list so the Log past workout button doesn't cover its end.
const _belowButton = EdgeInsets.only(bottom: 88);

/// Finished workouts, as a list by week (the phone default) or a month
/// calendar (the laptop default).
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key, this.today});

  /// For tests; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  /// null = pick by screen width.
  bool? _calendar;
  late final DateTime _today = dayOf(widget.today ?? DateTime.now());
  late DateTime _month = DateTime(_today.year, _today.month);
  late DateTime _day = _today;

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
    final history = ref.watch(historyProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wideWidth;
        final calendar = _calendar ?? wide;
        return Scaffold(
          appBar: AppBar(
            title: const Text('History'),
            actions: [
              IconButton(
                tooltip: calendar ? 'Show as list' : 'Show as calendar',
                icon: Icon(calendar ? Icons.view_list : Icons.calendar_month),
                onPressed: () => setState(() => _calendar = !calendar),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _logPast,
            icon: const Icon(Icons.add),
            label: const Text('Log past workout'),
          ),
          body: AsyncBody(
            value: history,
            onRetry: () => ref.invalidate(historyProvider),
            builder: (h) => Column(
              children: [
                if (h.offline) const _OfflineNotice(),
                Expanded(
                  child: calendar
                      ? _CalendarView(
                          sessions: h.sessions,
                          today: _today,
                          month: _month,
                          day: _day,
                          wide: wide,
                          onMonth: (m) => setState(() => _month = m),
                          onDay: (d) => setState(() => _day = d),
                        )
                      : _WeekList(sessions: h.sessions, today: _today),
                ),
              ],
            ),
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
    child: const Text('No signal: showing workouts saved on this phone.'),
  );
}

Future<void> _refresh(WidgetRef ref) => ref.refresh(historyProvider.future);

/// Newest first, under a heading per week.
class _WeekList extends ConsumerWidget {
  const _WeekList({required this.sessions, required this.today});

  final List<SessionSummary> sessions;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = MaterialLocalizations.of(context);
    final weeks = <DateTime, List<SessionSummary>>{};
    for (final s in sessions) {
      weeks
          .putIfAbsent(weekOf(s.startedAt, l10n.firstDayOfWeekIndex), () => [])
          .add(s);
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
      child: sessions.isEmpty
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
                _WeekSummary(weeks[thisWeek] ?? const []),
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
                  for (final s in list) _SessionTile(s),
                ],
              ],
            ),
    );
  }
}

/// This week's workouts and cardio time: no streaks, just what you did.
class _WeekSummary extends StatelessWidget {
  const _WeekSummary(this.sessions);

  final List<SessionSummary> sessions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final minutes = sessions.fold<int>(
      0,
      (n, s) => n + (s.cardio ? s.duration?.inMinutes ?? 0 : 0),
    );
    final time = minutes == 0
        ? '–'
        : minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
    Widget stat(String value, String label, {Color? color}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: text.headlineSmall?.copyWith(color: color)),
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
          child: Row(
            children: [
              stat(
                '${sessions.length}',
                'Workouts this week',
                color: scheme.brightness == Brightness.light
                    ? DeadBugColors.accentText
                    : scheme.primary,
              ),
              stat(time, 'Cardio this week'),
            ],
          ),
        ),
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
                        painter: _RingPainter(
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

/// How much of a workout was done, as a ring that fills clockwise from the
/// top: full for a finished one.
class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, {required this.color, required this.track});

  final double fraction;
  final Color color;
  final Color track;

  static const _width = 3.5;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(_width / 2);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _width
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * pi, false, stroke..color = track);
    if (fraction > 0) {
      canvas.drawArc(
        rect,
        -pi / 2,
        2 * pi * fraction,
        false,
        stroke..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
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
    required this.sessions,
    required this.today,
    required this.month,
    required this.day,
    required this.wide,
    required this.onMonth,
    required this.onDay,
  });

  final List<SessionSummary> sessions;
  final DateTime today;
  final DateTime month;
  final DateTime day;
  final bool wide;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final byDay = <DateTime, List<SessionSummary>>{};
    for (final s in sessions) {
      byDay.putIfAbsent(dayOf(s.startedAt), () => []).add(s);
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
            (d, list) => MapEntry(d, [for (final s in list) s.fractionDone]),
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
            for (final s in onThisDay) _SessionTile(s),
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
              for (final s in onThisDay) PastSessionPane(id: s.id),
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
