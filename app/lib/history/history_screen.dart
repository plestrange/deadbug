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

part 'history_weeks.dart';
part 'history_tiles.dart';
part 'history_calendar.dart';

/// Wide enough to show a day's workouts beside the calendar.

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
    // A computer opens on the calendar, a phone on the list.
    final computer = MediaQuery.sizeOf(context).width >= railWidth;
    final view = _view ?? (computer ? HistoryView.calendar : HistoryView.list);
    return Builder(
      builder: (context) {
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
