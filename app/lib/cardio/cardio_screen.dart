import 'dart:math' show ln10, log, max, pow;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/activity.dart';
import '../activities/health_connect.dart';
import '../api/api_client.dart';
import '../history/history.dart';
import '../providers.dart';
import '../screens/common.dart';
import 'cardio.dart';

/// Weeks on screen before the chart scrolls back.
const _visibleWeeks = 12;

/// Runs and rides week by week: a bar chart you can scroll back through, and
/// the weeks listed below. Volume, not progress.
class CardioScreen extends ConsumerStatefulWidget {
  const CardioScreen({super.key, this.today});

  /// For tests; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<CardioScreen> createState() => _CardioScreenState();
}

class _CardioScreenState extends ConsumerState<CardioScreen> {
  /// running, cycling, or null for both.
  String? _sport;
  var _measure = CardioMeasure.distance;
  final _open = <DateTime>{};

  Future<void> _refresh() async {
    await tryImportActivities(
      ref.read(apiClientProvider),
      ref.read(healthConnectProvider),
    );
    await ref.refresh(historyProvider.future).then((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(historyProvider);
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final l10n = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Cardio')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.go('/cardio/activities/new'),
        icon: const Icon(Icons.add),
        label: const Text('Add run or ride'),
      ),
      body: AsyncBody(
        value: history,
        onRetry: () => ref.invalidate(historyProvider),
        builder: (h) {
          final any = h.activities.any((a) => cardioSports.contains(a.sport));
          if (!any) {
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                children: const [
                  Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Your runs and rides show here week by week. They come '
                      'from Health Connect: connect it from the account menu. '
                      'Or add one by hand.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            );
          }
          final weeks = cardioWeeks(
            h.activities,
            today: widget.today ?? DateTime.now(),
            firstDayOfWeek: l10n.firstDayOfWeekIndex,
          );
          final sports = _sport == null ? cardioSports : [_sport!];
          return RefreshIndicator(
            onRefresh: _refresh,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: ListView(
                  // Room at the bottom for the add button.
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                  children: [
                    _Controls(
                      sport: _sport,
                      measure: _measure,
                      onSport: (s) => setState(() => _sport = s),
                      onMeasure: (m) => setState(() => _measure = m),
                    ),
                    const SizedBox(height: 16),
                    _ChartHeading(
                      sports: sports,
                      measure: _measure,
                      unit: unit,
                    ),
                    const SizedBox(height: 16),
                    _WeeklyChart(
                      weeks: weeks,
                      sports: sports,
                      measure: _measure,
                      unit: unit,
                      onTapWeek: (w) => setState(() => _open.add(w)),
                    ),
                    const SizedBox(height: 16),
                    for (final w in weeks.reversed)
                      _WeekRow(
                        week: w,
                        thisWeek: weeks.last.start,
                        sports: sports,
                        measure: _measure,
                        unit: unit,
                        open: _open.contains(w.start),
                        onToggle: () => setState(
                          () => _open.contains(w.start)
                              ? _open.remove(w.start)
                              : _open.add(w.start),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Each sport's colour in charts: picked to tell apart with colour blindness,
/// in light and dark.
Color sportColor(String sport, Brightness brightness) {
  final light = brightness == Brightness.light;
  return switch (sport) {
    'running' => light ? const Color(0xFF1BAF7A) : const Color(0xFF199E70),
    _ => light ? const Color(0xFF6250D6) : const Color(0xFF9085E9),
  };
}

String _sportName(String sport) => sport == 'running' ? 'Running' : 'Riding';

/// e.g. "3 runs", "1 ride"
String _count(String sport, int n) =>
    '$n ${sport == 'running' ? 'run' : 'ride'}${n == 1 ? '' : 's'}';

const _metersPerUnit = {'mi': 1609.344, 'km': 1000.0};

/// A week's total in the chart's units: miles or kilometres, or hours.
double _chartValue(CardioWeek w, String sport, CardioMeasure m, String unit) =>
    switch (m) {
      CardioMeasure.distance => w.meters(sport) / _metersPerUnit[unit]!,
      CardioMeasure.time => w.seconds(sport) / 3600,
    };

/// e.g. "12.4 mi", "1h 05m"; "–" for nothing.
String _total(CardioWeek w, String sport, CardioMeasure m, String unit) =>
    switch (m) {
      CardioMeasure.distance =>
        w.of(sport).isEmpty ? '–' : formatDistance(w.meters(sport), unit),
      CardioMeasure.time => formatTotalTime(w.seconds(sport)),
    };

class _Controls extends StatelessWidget {
  const _Controls({
    required this.sport,
    required this.measure,
    required this.onSport,
    required this.onMeasure,
  });

  final String? sport;
  final CardioMeasure measure;
  final ValueChanged<String?> onSport;
  final ValueChanged<CardioMeasure> onMeasure;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 8,
    children: [
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 'all', label: Text('All')),
          ButtonSegment(value: 'running', label: Text('Running')),
          ButtonSegment(value: 'cycling', label: Text('Riding')),
        ],
        selected: {sport ?? 'all'},
        onSelectionChanged: (s) => onSport(s.first == 'all' ? null : s.first),
      ),
      SegmentedButton<CardioMeasure>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: CardioMeasure.distance, label: Text('Distance')),
          ButtonSegment(value: CardioMeasure.time, label: Text('Time')),
        ],
        selected: {measure},
        onSelectionChanged: (s) => onMeasure(s.first),
      ),
    ],
  );
}

/// What the bars are, and a legend when there are two sports.
class _ChartHeading extends StatelessWidget {
  const _ChartHeading({
    required this.sports,
    required this.measure,
    required this.unit,
  });

  final List<String> sports;
  final CardioMeasure measure;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final per = switch (measure) {
      CardioMeasure.time => 'Hours',
      _ when unit == 'mi' => 'Miles',
      _ => 'Kilometres',
    };
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          sports.length == 1
              ? '${_sportName(sports.single)} · ${per.toLowerCase()} per week'
              : '$per per week',
          style: text.titleSmall,
        ),
        if (sports.length > 1)
          for (final s in sports)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Swatch(sportColor(s, scheme.brightness)),
                const SizedBox(width: 6),
                Text(
                  _sportName(s),
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

/// A round axis top: 1, 2, 2.5 or 5 times a power of ten, in four steps.
double _niceMax(double v) {
  if (v <= 0) return 4;
  final step = v / 4;
  final p = pow(10, (log(step) / ln10).floor()).toDouble();
  for (final m in [1, 2, 2.5, 5]) {
    if (m * p >= step) return m * p * 4;
  }
  return 40 * p;
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// One bar per week, the last [_visibleWeeks] on screen; scroll back for
/// earlier ones. The axis stays put and covers every week, so bars keep
/// their scale as you scroll.
class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart({
    required this.weeks,
    required this.sports,
    required this.measure,
    required this.unit,
    required this.onTapWeek,
  });

  final List<CardioWeek> weeks;
  final List<String> sports;
  final CardioMeasure measure;
  final String unit;
  final ValueChanged<DateTime> onTapWeek;

  static const _height = 200.0;
  static const _bottom = 22.0;
  static const _axisWidth = 36.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final l10n = MaterialLocalizations.of(context);
    double sum(CardioWeek w) =>
        sports.fold(0, (n, s) => n + _chartValue(w, s, measure, unit));
    final top = _niceMax(weeks.map(sum).fold(0.0, max));
    String axis(double v) =>
        v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return SizedBox(
      height: _height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: _axisWidth,
            // Each label centred on its grid line.
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i <= 4; i++)
                  Positioned(
                    left: 0,
                    top: (_height - _bottom) * (1 - i / 4) - 8,
                    height: 16,
                    child: Center(child: Text(axis(top * i / 4), style: muted)),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final slot = box.maxWidth / _visibleWeeks;
                final width = max(box.maxWidth, slot * weeks.length);
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true, // opens on this week
                  child: SizedBox(
                    width: width,
                    child: BarChart(
                      BarChartData(
                        minY: 0,
                        maxY: top,
                        alignment: BarChartAlignment.spaceAround,
                        borderData: FlBorderData(show: false),
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          horizontalInterval: top / 4,
                          getDrawingHorizontalLine: (_) => FlLine(
                            color: scheme.outlineVariant,
                            strokeWidth: 1,
                          ),
                        ),
                        titlesData: FlTitlesData(
                          leftTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          topTitles: const AxisTitles(),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: _bottom,
                              interval: 1,
                              getTitlesWidget: (x, meta) {
                                final i = x.toInt();
                                final w = weeks[i].start;
                                // A month's name under its first week.
                                final first =
                                    i == 0 ||
                                    weeks[i - 1].start.month != w.month;
                                return SideTitleWidget(
                                  meta: meta,
                                  child: Text(
                                    first ? _months[w.month - 1] : '',
                                    style: muted,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        barTouchData: BarTouchData(
                          touchCallback: (event, response) {
                            final spot = response?.spot;
                            if (event is FlTapUpEvent && spot != null) {
                              onTapWeek(weeks[spot.touchedBarGroupIndex].start);
                            }
                          },
                          touchTooltipData: BarTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            getTooltipColor: (_) => scheme.inverseSurface,
                            getTooltipItem: (group, i, rod, _) {
                              final w = weeks[i];
                              return BarTooltipItem(
                                'Week of ${l10n.formatShortMonthDay(w.start)}',
                                text.labelMedium!.copyWith(
                                  color: scheme.onInverseSurface,
                                  fontWeight: FontWeight.w700,
                                ),
                                children: [
                                  for (final s in sports)
                                    TextSpan(
                                      text:
                                          '\n${_sportName(s)} ${_total(w, s, measure, unit)}',
                                      style: text.labelMedium!.copyWith(
                                        color: scheme.onInverseSurface,
                                        fontWeight: FontWeight.w400,
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < weeks.length; i++)
                            _group(i, weeks[i], slot, scheme),
                        ],
                      ),
                      duration: Duration.zero,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  BarChartGroupData _group(
    int i,
    CardioWeek w,
    double slot,
    ColorScheme scheme,
  ) {
    final values = [for (final s in sports) _chartValue(w, s, measure, unit)];
    final total = values.fold(0.0, (a, b) => a + b);
    var from = 0.0;
    final stack = <BarChartRodStackItem>[];
    for (var k = 0; k < sports.length; k++) {
      if (values[k] <= 0) continue;
      stack.add(
        BarChartRodStackItem(
          from,
          from + values[k],
          sportColor(sports[k], scheme.brightness),
          // A thin gap in the card's colour between the two sports.
          borderSide: from > 0
              ? BorderSide(color: scheme.surface, width: 2)
              : BorderSide.none,
        ),
      );
      from += values[k];
    }
    return BarChartGroupData(
      x: i,
      barRods: [
        BarChartRodData(
          toY: total,
          width: (slot * 0.55).clamp(6, 28),
          color: stack.isEmpty
              ? Colors.transparent
              : sportColor(sports.first, scheme.brightness),
          rodStackItems: stack.length > 1 ? stack : const [],
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
      ],
    );
  }
}

/// A week's totals; opens to its runs and rides.
class _WeekRow extends StatelessWidget {
  const _WeekRow({
    required this.week,
    required this.thisWeek,
    required this.sports,
    required this.measure,
    required this.unit,
    required this.open,
    required this.onToggle,
  });

  final CardioWeek week;
  final DateTime thisWeek;
  final List<String> sports;
  final CardioMeasure measure;
  final String unit;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final l10n = MaterialLocalizations.of(context);
    final lastWeek = DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7);
    final heading = switch (week.start) {
      final w when w == thisWeek => 'This week',
      final w when w == lastWeek => 'Last week',
      final w when w.year == thisWeek.year =>
        'Week of ${l10n.formatShortMonthDay(w)}',
      final w => 'Week of ${l10n.formatShortDate(w)}',
    };
    final done = [
      for (final a in week.activities)
        if (sports.contains(a.sport)) a,
    ];
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: done.isEmpty ? null : onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(heading, style: text.titleSmall),
                        const SizedBox(height: 4),
                        if (done.isEmpty)
                          Text(
                            sports.length == 1
                                ? 'No ${sports.single == 'running' ? 'runs' : 'rides'}'
                                : 'No runs or rides',
                            style: muted,
                          )
                        else
                          Wrap(
                            spacing: 16,
                            runSpacing: 2,
                            children: [
                              for (final s in sports)
                                if (week.of(s).isNotEmpty)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _Swatch(sportColor(s, scheme.brightness)),
                                      const SizedBox(width: 6),
                                      Text(
                                        _total(week, s, measure, unit),
                                        style: text.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        ' · ${_count(s, week.of(s).length)}',
                                        style: muted,
                                      ),
                                    ],
                                  ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (done.isNotEmpty)
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          ),
          if (open)
            for (final a in done) _ActivityLine(a, unit: unit),
        ],
      ),
    );
  }
}

/// One run or ride inside an open week.
class _ActivityLine extends StatelessWidget {
  const _ActivityLine(this.activity, {required this.unit});

  final ActivitySummary activity;
  final String unit;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final scheme = Theme.of(context).colorScheme;
    final speed = rate(a.sport, a.durationS, a.distanceM, unit);
    return ListTile(
      dense: true,
      leading: Icon(
        a.running ? Icons.directions_run : Icons.directions_bike,
        color: sportColor(a.sport, scheme.brightness),
      ),
      title: Text(
        '${_weekdays[a.startedAt.toLocal().weekday - 1]} · ${a.name}',
      ),
      subtitle: Text(
        [
          if (a.distanceM != null) formatDistance(a.distanceM!, unit),
          formatDuration(a.durationS),
          '${speed.value} ${speed.label.replaceFirst('Pace ', '')}',
        ].join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.go('/cardio/activities/${a.id}'),
    );
  }
}
