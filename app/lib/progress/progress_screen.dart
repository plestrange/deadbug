import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../bands/bands.dart';
import '../screens/account_menu.dart';
import '../screens/common.dart';
import 'progress.dart';

/// Every exercise you've logged, with its best set and a small trend line.
class ProgressScreen extends ConsumerWidget {
  const ProgressScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(progressProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Progress'),
        actions: const [AccountMenu()],
      ),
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
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: exercises.length + 1,
                      itemBuilder: (context, i) => i == 0
                          ? const _RepMaxesLink()
                          : _ExerciseRow(exercises[i - 1]),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Opens the Rep maxes screen: every lift's maxes together.
class _RepMaxesLink extends StatelessWidget {
  const _RepMaxesLink();

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      leading: const Icon(Icons.emoji_events_outlined),
      title: const Text('Rep maxes'),
      subtitle: const Text('Your heaviest for each rep count, every lift'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.go('/progress/rep-maxes'),
    ),
  );
}

class _ExerciseRow extends ConsumerWidget {
  const _ExerciseRow(this.progress);

  final ExerciseProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = MaterialLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final bands = ref.watch(knownBandsProvider);
    final last = progress.points.last;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/progress/${progress.exerciseId}'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(progress.name, style: text.titleMedium),
                      Text(
                        '${progress.hasLines ? '${progress.resistanceName} · best' : 'Best'} '
                        '${progress.bestLabel(bands)} · '
                        'last ${l10n.formatShortMonthDay(last.startedAt.toLocal())}',
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          progress.measure == 'band'
                              ? bands.label(last.bandId)
                              : progress.format(last.value),
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 2),
                        TrendIcon(progress.trend),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(width: 72, height: 22, child: Sparkline(progress)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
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
