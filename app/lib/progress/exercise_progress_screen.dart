import '../bands/band_widgets.dart';
import '../bands/bands.dart';

import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart' show convertWeight;
import '../history/history.dart';
import '../models/resistance.dart';
import '../sessions/session.dart';
import 'rep_max_widgets.dart';
import '../screens/common.dart';
import '../theme.dart';
import 'progress.dart';
import 'progress_screen.dart';

/// One exercise over time: the best set from each workout as a chart, and
/// every set logged, newest first.
class ExerciseProgressScreen extends ConsumerWidget {
  const ExerciseProgressScreen({super.key, required this.exerciseId});

  final String exerciseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(exerciseProgressProvider(exerciseId));
    return Scaffold(
      appBar: AppBar(title: Text(progress.value?.name ?? 'Progress')),
      body: AsyncBody(
        value: progress,
        onRetry: () => ref.invalidate(exerciseProgressProvider(exerciseId)),
        builder: (p) =>
            p.points.isEmpty && p.weightLines.every((l) => l.repMaxes.isEmpty)
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Not logged yet. Its progress shows here once you finish '
                    'a workout with it.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : _Progress(p),
      ),
    );
  }
}

class _Progress extends ConsumerWidget {
  const _Progress(this.progress);

  final ExerciseProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = MaterialLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final bands = ref.watch(knownBandsProvider);
    final workouts = progress.workouts;
    final estimate = progress.bestEstimate;
    final chartHeight = progress.hasLines ? 180.0 : 220.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 32,
              runSpacing: 12,
              children: [
                if (!progress.hasLines && progress.points.isNotEmpty) ...[
                  _Stat('Best', progress.bestLabel(bands)),
                  _Stat(
                    'Last time',
                    progress.show(progress.points.last, bands),
                    trailing: TrendIcon(progress.trend),
                  ),
                  if (estimate != null)
                    _Stat(
                      'Est. 1RM',
                      progress.format(estimate),
                      detail: 'best, estimated',
                    ),
                ],
                if (workouts.isNotEmpty)
                  _Stat(
                    'Done',
                    workouts.length == 1 ? 'Once' : '${workouts.length} times',
                    detail:
                        'since ${l10n.formatShortDate(workouts.first.startedAt.toLocal())}',
                  ),
              ],
            ),
            const SizedBox(height: 24),
            for (final lines in progress.charts) ...[
              if (progress.hasLines)
                for (final line in lines)
                  _LineSummary(line, bands: bands, keyed: lines.length > 1),
              ..._charts(context, lines, bands, chartHeight),
            ],
            for (final line in progress.weightLines)
              RepMaxTable(progress, line),
            AddMaxButton(progress),
            const SizedBox(height: 16),
            if (workouts.isNotEmpty)
              Text('Every time', style: text.titleMedium),
            for (final p in workouts.reversed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.formatMediumDate(p.startedAt.toLocal())),
                subtitle: Text(
                  [
                    describeSetList(p.sets, bands: bands),
                    if (_volume(p.sets) case final v?)
                      'volume ${wholeWithCommas(v.weight)} ${v.unit}',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/history/${p.sessionId}'),
              ),
          ],
        ),
      ),
    );
  }

  /// A weight's estimated 1RM and volume each workout; anything else's best
  /// set.
  List<Widget> _charts(
    BuildContext context,
    List<ExerciseProgress> lines,
    Bands bands,
    double height,
  ) {
    final text = Theme.of(context).textTheme;
    Widget chart(String title, List<ExerciseProgress> lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: text.titleSmall),
        const SizedBox(height: 12),
        SizedBox(
          height: height,
          child: ProgressChart(lines, bands: bands),
        ),
        const SizedBox(height: 24),
      ],
    );
    List<ExerciseProgress> charting(double? Function(ProgressPoint) value) => [
      for (final l in lines)
        if (l.charting(value) case final c when c.points.isNotEmpty) c,
    ];
    final unit = lines.first.unitLabel;
    if (lines.first.loaded) {
      return [chart('Best set each workout ($unit added or assisted)', lines)];
    }
    if (lines.first.measure != 'weight') {
      return [chart('Best set each workout ($unit)', lines)];
    }
    final estimates = charting((p) => p.estimated1rm);
    final volumes = charting((p) => p.volume);
    return [
      estimates.isEmpty
          ? chart('Heaviest set each workout ($unit)', lines)
          : chart('Estimated 1RM each workout ($unit)', estimates),
      if (volumes.isNotEmpty)
        chart('Volume each workout ($unit, weight × reps)', volumes),
    ];
  }
}

/// A workout's weight × reps over every set, in the unit most of them show.
({double weight, String unit})? _volume(List<SetLog> sets) {
  final weighed = [
    for (final s in sets)
      if (s.resistance != loadedBodyweight &&
          s.weight != null &&
          s.weightUnit != null &&
          (s.reps ?? 0) > 0)
        s,
  ];
  if (weighed.isEmpty) return null;
  final unit = weighed.first.weightUnit!;
  return (
    weight: weighed.fold(
      0.0,
      (sum, s) => sum + convertWeight(s.weight!, s.weightUnit!, unit) * s.reps!,
    ),
    unit: unit,
  );
}

/// "● Kettlebell   Best 35 lb · last 35 lb ↑": one line's numbers, and the
/// chart's key when it shows more than one ([keyed]).
class _LineSummary extends StatelessWidget {
  const _LineSummary(this.line, {required this.bands, required this.keyed});

  final ExerciseProgress line;
  final Bands bands;
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          if (keyed) ...[
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: lineColor(context, line),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(line.resistanceName ?? 'Other', style: text.titleMedium),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Best ${line.bestLabel(bands)} · '
              'last ${line.show(line.points.last, bands)}',
              textAlign: TextAlign.end,
              style: text.bodyMedium,
            ),
          ),
          const SizedBox(width: 4),
          TrendIcon(line.trend),
        ],
      ),
    );
  }
}

/// A weight's line among others: always the same colour for the same thing.
Color lineColor(BuildContext context, ExerciseProgress line) =>
    Theme.of(context).brightness == Brightness.light
    ? DeadBugColors.resistanceLines[line.resistance] ??
          Theme.of(context).colorScheme.primary
    : DeadBugColors.resistanceLinesDark[line.resistance] ??
          Theme.of(context).colorScheme.primary;

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.detail, this.trailing});

  final String label;
  final String value;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.labelMedium?.copyWith(color: muted)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: text.headlineSmall),
            if (trailing != null) ...[const SizedBox(width: 4), trailing!],
          ],
        ),
        if (detail != null)
          Text(detail!, style: text.bodySmall?.copyWith(color: muted)),
      ],
    );
  }
}

/// The best set from each workout, spaced by date, from zero. Several lines
/// are weights with different things.
class ProgressChart extends StatelessWidget {
  const ProgressChart(this.lines, {super.key, this.bands});

  final List<ExerciseProgress> lines;

  /// Names the bands, for an exercise measured by band.
  final Bands? bands;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final progress = lines.first;
    final unit = progress.weightUnit;
    final start = dayOf(
      lines
          .map((l) => l.points.first.startedAt)
          .reduce((a, b) => a.isBefore(b) ? a : b),
    );
    double x(DateTime t) =>
        t.toLocal().difference(start).inMinutes / Duration.minutesPerDay;
    final spots = [
      for (final l in lines)
        [
          for (final p in l.points)
            FlSpot(x(p.startedAt), l.valueIn(unit, p.value)),
        ],
    ];
    // At least a week wide, so one or two workouts don't fill the chart.
    final days = max(
      7.0,
      spots.map((s) => s.last.x).reduce(max).ceilToDouble(),
    );
    // By band: one row per band in the set, each labelled with its colour.
    final byBand = progress.measure == 'band';
    final known = bands ?? Bands.empty;
    final kind = byBand ? known.kindOf(progress.points.last.bandId) : null;
    final bandRows = max(
      kind?.bands.length ?? 0,
      progress.points.map((p) => p.value).reduce(max).toInt(),
    );
    final top = byBand
        ? bandRows + 0.5
        : lines.map((l) => l.valueIn(unit, l.best)).reduce(max) * 1.15;
    // Assistance on a bodyweight lift goes below zero.
    final low = byBand
        ? 0.0
        : min(
            0.0,
            [
              for (final l in lines)
                for (final p in l.points) l.valueIn(unit, p.value),
            ].reduce(min),
          );
    final interval = byBand
        ? 1.0
        : _niceStep(progress.loaded ? max(max(top, 0.0) - low, 10.0) : top);
    // All the way up to bodyweight, if that's the highest, and a little over.
    final high = top > 0 ? top : interval / 2;
    Color color(ExerciseProgress l) =>
        lines.length > 1 ? lineColor(context, l) : colors.primary;
    Color dotColor(int i) {
      final band = known.band(progress.points[i].bandId);
      return band == null ? colors.primary : band.color;
    }

    return LineChart(
      LineChartData(
        minX: -0.5,
        maxX: days + 0.5,
        minY: byBand ? 0.5 : (low / interval).floor() * interval,
        maxY: high,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: colors.outlineVariant, strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 40,
              interval: interval,
              getTitlesWidget: (value, meta) {
                if (value > meta.max - 0.001) {
                  return const SizedBox.shrink(); // not a gridline
                }
                if (!byBand) {
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      progress.loaded && value == 0
                          ? 'BW'
                          : meta.formattedValue,
                      style: small,
                    ),
                  );
                }
                final i = value.round() - 1;
                final band = kind != null && i >= 0 && i < kind.bands.length
                    ? kind.bands[i]
                    : null;
                if (band == null || (value - value.round()).abs() > 0.01) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  child: Tooltip(
                    message: band.label,
                    child: BandSwatch(band.colour, size: 14),
                  ),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: max(1, (days / 4).ceilToDouble()),
              getTitlesWidget: (value, meta) => value < 0 || value > days
                  ? const SizedBox.shrink()
                  : SideTitleWidget(
                      meta: meta,
                      child: Text(
                        l10n.formatShortMonthDay(
                          DateTime(
                            start.year,
                            start.month,
                            start.day + value.round(),
                          ),
                        ),
                        style: small,
                      ),
                    ),
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipColor: (_) => colors.inverseSurface,
            getTooltipItems: (touched) => [
              for (final t in touched)
                LineTooltipItem(
                  '${lines.length > 1 ? '${lines[t.barIndex].resistanceName} ' : ''}'
                  '${lines[t.barIndex].show(lines[t.barIndex].points[t.spotIndex], known)}\n'
                  '${l10n.formatShortMonthDay(lines[t.barIndex].points[t.spotIndex].startedAt.toLocal())}',
                  TextStyle(color: colors.onInverseSurface),
                ),
            ],
          ),
        ),
        lineBarsData: [
          for (final (i, l) in lines.indexed)
            LineChartBarData(
              spots: spots[i],
              color: color(l),
              barWidth: 3,
              dotData: FlDotData(
                getDotPainter: (_, _, _, i) => FlDotCirclePainter(
                  radius: byBand ? 6 : 4,
                  color: byBand ? dotColor(i) : color(l),
                  strokeWidth: byBand ? 1.5 : 0,
                  strokeColor: colors.outline,
                ),
              ),
            ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

/// A round gridline step giving about four lines up to [top].
double _niceStep(double top) {
  final rough = top / 4;
  final magnitude = pow(10, (log(rough) / ln10).floor()).toDouble();
  for (final step in [1, 2, 5, 10]) {
    if (rough <= step * magnitude) return step * magnitude;
  }
  return 10 * magnitude;
}
