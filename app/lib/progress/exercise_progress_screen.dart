import '../bands/band_widgets.dart';
import '../bands/bands.dart';

import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../history/history.dart';
import '../screens/common.dart';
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
        builder: (p) => p.points.isEmpty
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
    final points = progress.points;
    final first = points.first.startedAt.toLocal();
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
                _Stat('Best', progress.show(progress.bestPoint, bands)),
                _Stat(
                  'Last time',
                  progress.show(points.last, bands),
                  trailing: TrendIcon(progress.trend),
                ),
                _Stat(
                  'Done',
                  points.length == 1 ? 'Once' : '${points.length} times',
                  detail: 'since ${l10n.formatShortDate(first)}',
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              'Best set each workout (${progress.unitLabel})',
              style: text.titleSmall,
            ),
            const SizedBox(height: 12),
            SizedBox(height: 220, child: ProgressChart(progress, bands: bands)),
            const SizedBox(height: 24),
            Text('Every time', style: text.titleMedium),
            for (final p in points.reversed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.formatMediumDate(p.startedAt.toLocal())),
                subtitle: Text(describeSetList(p.sets, bands: bands)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/history/${p.sessionId}'),
              ),
          ],
        ),
      ),
    );
  }
}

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

/// The best set from each workout, spaced by date, from zero.
class ProgressChart extends StatelessWidget {
  const ProgressChart(this.progress, {super.key, this.bands});

  final ExerciseProgress progress;

  /// Names the bands, for an exercise measured by band.
  final Bands? bands;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final start = dayOf(progress.points.first.startedAt);
    double x(DateTime t) =>
        t.toLocal().difference(start).inMinutes / Duration.minutesPerDay;
    final spots = [
      for (final p in progress.points) FlSpot(x(p.startedAt), p.value),
    ];
    // At least a week wide, so one or two workouts don't fill the chart.
    final days = max(7.0, spots.last.x.ceilToDouble());
    // By band: one row per band in the set, each labelled with its colour.
    final byBand = progress.measure == 'band';
    final known = bands ?? Bands.empty;
    final kind = byBand ? known.kindOf(progress.points.last.bandId) : null;
    final bandRows = max(
      kind?.bands.length ?? 0,
      progress.points.map((p) => p.value).reduce(max).toInt(),
    );
    final top = byBand ? bandRows + 0.5 : progress.best * 1.15;
    final interval = byBand ? 1.0 : _niceStep(top);
    Color dotColor(int i) {
      final band = known.band(progress.points[i].bandId);
      return band == null ? colors.primary : band.color;
    }

    return LineChart(
      LineChartData(
        minX: -0.5,
        maxX: days + 0.5,
        minY: byBand ? 0.5 : 0,
        maxY: top,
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
                    child: Text(meta.formattedValue, style: small),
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
                  '${progress.show(progress.points[t.spotIndex], known)}\n'
                  '${l10n.formatShortMonthDay(progress.points[t.spotIndex].startedAt.toLocal())}',
                  TextStyle(color: colors.onInverseSurface),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            color: colors.primary,
            barWidth: 3,
            dotData: FlDotData(
              getDotPainter: (_, _, _, i) => FlDotCirclePainter(
                radius: byBand ? 6 : 4,
                color: byBand ? dotColor(i) : colors.primary,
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
