import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../screens/common.dart';
import 'progress.dart';

/// Every exercise you've logged, with its best set and a small trend line.
class ProgressScreen extends ConsumerWidget {
  const ProgressScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(progressProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      body: AsyncBody(
        value: progress,
        onRetry: () => ref.invalidate(progressProvider),
        builder: (exercises) => exercises.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Finish a workout to see your progress here.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(progressProvider.future),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: ListView.separated(
                      itemCount: exercises.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _ExerciseRow(exercises[i]),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow(this.progress);

  final ExerciseProgress progress;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final last = progress.points.last;
    return ListTile(
      title: Text(progress.name),
      subtitle: Text(
        'Best ${progress.format(progress.best)} · '
        'last ${l10n.formatShortMonthDay(last.startedAt.toLocal())}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            progress.format(last.value),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(width: 4),
          TrendIcon(progress.trend),
          const SizedBox(width: 12),
          SizedBox(width: 64, height: 28, child: Sparkline(progress)),
        ],
      ),
      onTap: () => context.go('/progress/${progress.exerciseId}'),
    );
  }
}

class TrendIcon extends StatelessWidget {
  const TrendIcon(this.trend, {super.key});

  final Trend trend;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return switch (trend) {
      Trend.up => Icon(
        Icons.arrow_upward,
        size: 18,
        color: colors.primary,
        semanticLabel: 'Up from last time',
      ),
      Trend.down => Icon(
        Icons.arrow_downward,
        size: 18,
        color: colors.error,
        semanticLabel: 'Down from last time',
      ),
      Trend.flat => Icon(
        Icons.arrow_forward,
        size: 18,
        color: colors.outline,
        semanticLabel: 'Same as last time',
      ),
    };
  }
}

/// The last dozen workouts' best sets, as a line with no axes.
class Sparkline extends StatelessWidget {
  const Sparkline(this.progress, {super.key});

  final ExerciseProgress progress;

  static const _recent = 12;

  @override
  Widget build(BuildContext context) {
    final points = progress.points.length > _recent
        ? progress.points.sublist(progress.points.length - _recent)
        : progress.points;
    final values = [for (final p in points) p.value];
    final low = values.reduce((a, b) => a < b ? a : b);
    final high = values.reduce((a, b) => a > b ? a : b);
    // A flat line sits in the middle rather than on an edge.
    final pad = high == low ? 1.0 : (high - low) * 0.15;
    return ExcludeSemantics(
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: points.length == 1 ? 1 : points.length - 1,
          minY: low - pad,
          maxY: high + pad,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          titlesData: const FlTitlesData(show: false),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (final (i, v) in values.indexed) FlSpot(i.toDouble(), v),
                if (values.length == 1) FlSpot(1, values.single),
              ],
              color: Theme.of(context).colorScheme.primary,
              barWidth: 2,
              dotData: const FlDotData(show: false),
            ),
          ],
        ),
        duration: Duration.zero,
      ),
    );
  }
}
