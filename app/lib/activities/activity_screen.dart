import 'dart:async';
import 'dart:math' show max, min;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../history/history.dart' show historyProvider;
import '../providers.dart';
import '../screens/common.dart';
import 'activity.dart';
import '../text_limits.dart';

final activityProvider = FutureProvider.autoDispose.family<Activity, String>((
  ref,
  id,
) async {
  return Activity.fromJson(
    (await ref.watch(apiClientProvider).get('/activities/$id'))
        as Map<String, dynamic>,
  );
});

/// A run or ride, imported from Health Connect or added by hand: its numbers,
/// heart rate, how it felt, and a link to the rest in the app that recorded
/// it.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(activityProvider(id));
    return Scaffold(
      appBar: AppBar(
        title: Text(activity.value?.name ?? 'Activity'),
        actions: [
          if (activity.value case final a?)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (choice) => switch (choice) {
                'edit' => context.push(
                  '${GoRouterState.of(context).uri.path}/edit',
                ),
                'delete' => _delete(context, ref, a),
                _ => _hide(context, ref, a),
              },
              itemBuilder: (context) => a.manual
                  ? const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ]
                  : const [PopupMenuItem(value: 'hide', child: Text('Hide'))],
            ),
        ],
      ),
      body: AsyncBody(
        value: activity,
        onRetry: () => ref.invalidate(activityProvider(id)),
        builder: (a) => _ActivityDetails(a),
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Activity a) async {
    final what = a.name.toLowerCase();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete this $what?'),
        content: const Text('It leaves History and Cardio.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final back = _tab(context);
    try {
      await ref.read(apiClientProvider).delete('/activities/${a.id}');
      ref.invalidate(historyProvider);
      if (context.mounted) context.go(back);
      messenger.showSnackBar(SnackBar(content: Text('Deleted the $what')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Back to History, where it's listed.
  static String _tab(BuildContext context) => '/history';

  Future<void> _hide(BuildContext context, WidgetRef ref, Activity a) async {
    final what = a.name.toLowerCase();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Hide this $what?'),
        content: Text(
          'It leaves History and Cardio and won\'t come back when runs and rides are '
          'imported again. It stays in Health Connect and '
          '${a.sourceApp.contains('garmin') ? 'Garmin Connect' : 'the app that recorded it'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hide'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final back = _tab(context);
    try {
      await ref.read(apiClientProvider).patch('/activities/${a.id}', {
        'hidden': true,
      });
      ref.invalidate(historyProvider);
      if (context.mounted) context.go(back);
      messenger.showSnackBar(SnackBar(content: Text('Hid the $what')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// Type in the distance the watch's own app shows, for a run whose distance
/// was only estimated.
Future<void> _editDistance(
  BuildContext context,
  WidgetRef ref,
  Activity a,
  String unit,
) async {
  final n = await showDialog<double>(
    context: context,
    builder: (context) => _DistanceDialog(
      initial: a.distanceM == null ? null : metersTo(a.distanceM!, unit),
      unit: unit,
    ),
  );
  if (n == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(apiClientProvider).patch('/activities/${a.id}', {
      'distance_m': metersFrom(n, unit),
    });
    ref.invalidate(activityProvider(a.id));
    ref.invalidate(historyProvider);
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

class _DistanceDialog extends StatefulWidget {
  const _DistanceDialog({required this.initial, required this.unit});

  final double? initial;
  final String unit;

  @override
  State<_DistanceDialog> createState() => _DistanceDialogState();
}

class _DistanceDialogState extends State<_DistanceDialog> {
  late final _field = TextEditingController(
    text: widget.initial?.toStringAsFixed(2) ?? '',
  );

  double? get _value {
    final n = double.tryParse(_field.text.trim().replaceAll(',', '.'));
    return n != null && n > 0 && n < 1000 ? n : null;
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void save() {
      if (_value case final n?) Navigator.pop(context, n);
    }

    return AlertDialog(
      title: const Text('Distance'),
      content: TextField(
        controller: _field,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          suffixText: widget.unit,
          helperText: 'As your watch\'s app shows it',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _value == null ? null : save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _ActivityDetails extends ConsumerWidget {
  const _ActivityDetails(this.a);

  final Activity a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final speed = rate(a.sport, a.durationS, a.distanceM, unit);
    final l10n = MaterialLocalizations.of(context);
    final local = a.startedAt.toLocal();
    final link = detailsLink(a);

    Widget card(String? title, Widget child) => Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) ...[
              Text(
                title,
                style: text.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
            ],
            child,
          ],
        ),
      ),
    );

    final more = [
      if (a.elevationGainM case final m?)
        _Stat(formatElevation(m, unit), 'Elevation gain', size: 20),
      if (a.caloriesKcal case final kcal?) _Stat('$kcal', 'Calories', size: 20),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            '${l10n.formatFullDate(local).split(',').first}, '
            '${l10n.formatShortMonthDay(local)} · '
            '${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(local))}',
            style: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        card(
          null,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _Stat(
                    a.distanceM == null
                        ? '–'
                        : formatDistance(a.distanceM!, unit),
                    'Distance',
                  ),
                  _Stat(formatDuration(a.durationS), 'Time'),
                  _Stat(speed.value, speed.label),
                ],
              ),
              if (a.distanceTypable)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          a.distanceEntered ? 'Distance entered by you.' : 'Distance worked out from your speed: none was recorded.',
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _editDistance(context, ref, a, unit),
                        child: const Text('Edit'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (a.heartRateAvg != null || a.heartRate.isNotEmpty)
          card(
            'Heart rate',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _Stat('${a.heartRateAvg ?? '–'}', 'Average bpm', size: 20),
                    _Stat('${a.heartRateMax ?? '–'}', 'Max bpm', size: 20),
                  ],
                ),
                if (a.heartRate.length >= 2) ...[
                  const SizedBox(height: 12),
                  SizedBox(height: 120, child: _HeartRateChart(a.heartRate)),
                ],
              ],
            ),
          ),
        if (more.isNotEmpty) card('More', Row(children: more)),
        card('How did it feel?', _Feeling(a)),
        if (a.manual)
          Text(
            'Added by hand.',
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        if (link != null) ...[
          FilledButton.tonalIcon(
            onPressed: () => _open(context, link.url),
            icon: const Icon(Icons.open_in_new),
            label: Text(link.label),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Map, splits and more.',
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _open(BuildContext context, Uri url) async {
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Couldn't open the link")));
    }
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, {this.size = 26});

  final String value;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // Room between neighbours when a value fills its share.
            padding: const EdgeInsets.only(right: 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: size,
                ),
              ),
            ),
          ),
          Text(
            label,
            style: text.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Heart rate over the activity, by minute.
class _HeartRateChart extends StatelessWidget {
  const _HeartRateChart(this.samples);

  final List<({int seconds, int bpm})> samples;

  static const _line = Color(0xFFC0392B);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);
    final bpms = samples.map((s) => s.bpm);
    final low = ((bpms.reduce(min) - 5) / 20).floor() * 20.0;
    final high = ((bpms.reduce(max) + 5) / 20).ceil() * 20.0;
    final minutes = samples.last.seconds / 60;
    final step = switch (minutes) {
      <= 10 => 2.0,
      <= 30 => 5.0,
      <= 60 => 10.0,
      <= 120 => 20.0,
      _ => 30.0,
    };
    Widget label(double value, TitleMeta meta, String text) =>
        // Skip the edge labels that would crowd the last gridline.
        value != meta.min && (meta.max - value) < meta.appliedInterval * 0.6
        ? const SizedBox.shrink()
        : SideTitleWidget(
            meta: meta,
            child: Text(text, style: small),
          );
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: minutes,
        minY: low,
        maxY: high,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: 20,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant, strokeWidth: 1),
        ),
        lineTouchData: const LineTouchData(enabled: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 34,
              interval: 20,
              getTitlesWidget: (v, meta) => label(v, meta, '${v.round()}'),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: step,
              getTitlesWidget: (v, meta) => label(v, meta, '${v.round()} min'),
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final s in samples) FlSpot(s.seconds / 60, s.bpm.toDouble()),
            ],
            isCurved: true,
            preventCurveOverShooting: true,
            dotData: const FlDotData(show: false),
            color: _line,
            barWidth: 2.5,
            belowBarData: BarAreaData(
              show: true,
              color: _line.withValues(alpha: 0.12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Chips for how it felt, plus a line of detail. Saved as you go.
class _Feeling extends ConsumerStatefulWidget {
  const _Feeling(this.activity);

  final Activity activity;

  @override
  ConsumerState<_Feeling> createState() => _FeelingState();
}

class _FeelingState extends ConsumerState<_Feeling> {
  late String? _feeling = widget.activity.feeling;
  late final _notes = TextEditingController(text: widget.activity.notes);
  late String _savedNotes = widget.activity.notes ?? '';
  Timer? _typing;

  /// Kept for the save on the way out, when ref can't be used any more.
  late ProviderContainer _container;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  @override
  void dispose() {
    _typing?.cancel();
    _saveNotes(); // leaving mid-sentence still keeps it
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save(Map<String, Object?> fields) async {
    try {
      await _container
          .read(apiClientProvider)
          .patch('/activities/${widget.activity.id}', fields);
      // Not this page's provider: reloading it mid-typing would lose focus.
      // It's autoDispose, so the next visit fetches it fresh.
      _container.invalidate(historyProvider);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.statusCode == 0 ? 'No signal: not saved.' : e.message,
            ),
          ),
        );
      }
    }
  }

  void _saveNotes() {
    final notes = _notes.text.trim();
    if (notes == _savedNotes) return;
    _savedNotes = notes;
    _save({'notes': notes.isEmpty ? null : notes});
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (value, label) in feelings)
              ChoiceChip(
                label: Text(label),
                selected: _feeling == value,
                onSelected: (on) {
                  setState(() => _feeling = on ? value : null);
                  _save({'feeling': _feeling});
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          inputFormatters: textLimit,
          controller: _notes,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Add detail'),
          onChanged: (_) {
            _typing?.cancel();
            _typing = Timer(const Duration(seconds: 1), _saveNotes);
          },
          onSubmitted: (_) => _saveNotes(),
        ),
      ],
    );
  }
}
