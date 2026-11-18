import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../history/history.dart' show historyProvider;
import '../providers.dart';
import '../screens/common.dart';
import 'activity.dart';
import 'activity_screen.dart' show activityProvider;

/// "1:02:03", "32:10" or "45" (minutes) as seconds; null if it isn't a time.
int? parseDuration(String text) {
  final parts = text.trim().split(':');
  if (parts.length > 3 || parts.any((p) => p.trim().isEmpty)) return null;
  final n = [for (final p in parts) int.tryParse(p.trim())];
  if (n.any((x) => x == null || x < 0)) return null;
  final [...hm, last] = n.cast<int>();
  final seconds = switch (n.length) {
    1 => last * 60, // a bare number is minutes
    2 => hm[0] * 60 + last,
    _ => hm[0] * 3600 + hm[1] * 60 + last,
  };
  if (n.length > 1 && last >= 60) return null;
  if (n.length == 3 && hm[1] >= 60) return null;
  return seconds;
}

const _metersPer = {'mi': 1609.344, 'km': 1000.0};

/// Add a run or ride by hand, for one done without the watch or one Garmin
/// never sent; or, with [id], change one added that way.
class AddActivityScreen extends ConsumerWidget {
  const AddActivityScreen({super.key, this.id, this.now});

  final String? id;

  /// For tests; defaults to now.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    if (id == null) return _Form(unit: unit, now: now ?? DateTime.now());
    final activity = ref.watch(activityProvider(id!));
    return switch (activity) {
      AsyncData(:final value) => _Form(
        unit: unit,
        now: now ?? DateTime.now(),
        original: value,
      ),
      _ => Scaffold(
        appBar: AppBar(title: const Text('Edit')),
        body: AsyncBody(
          value: activity,
          onRetry: () => ref.invalidate(activityProvider(id!)),
          builder: (_) => const SizedBox(),
        ),
      ),
    };
  }
}

class _Form extends ConsumerStatefulWidget {
  const _Form({required this.unit, required this.now, this.original});

  final String unit;
  final DateTime now;
  final Activity? original;

  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  late String _sport = widget.original?.sport == 'cycling'
      ? 'cycling'
      : 'running';

  /// Today, to the last 5 minutes, unless editing.
  late DateTime _start =
      widget.original?.startedAt.toLocal() ??
      DateTime(
        widget.now.year,
        widget.now.month,
        widget.now.day,
        widget.now.hour,
        widget.now.minute - widget.now.minute % 5,
      );
  late final _time = TextEditingController(
    text: widget.original == null
        ? ''
        : formatDuration(widget.original!.durationS),
  );
  late final _distance = TextEditingController(
    text: switch (widget.original?.distanceM) {
      final m? => _trim(m / _metersPer[widget.unit]!),
      null => '',
    },
  );
  late final _heartRate = TextEditingController(
    text: widget.original?.heartRateAvg?.toString() ?? '',
  );
  bool _tried = false;
  bool _saving = false;

  static String _trim(double n) =>
      n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  @override
  void dispose() {
    _time.dispose();
    _distance.dispose();
    _heartRate.dispose();
    super.dispose();
  }

  int? get _seconds => parseDuration(_time.text);

  /// Null when left empty; NaN when it isn't a number.
  double? get _meters {
    final text = _distance.text.trim().replaceAll(',', '.');
    if (text.isEmpty) return null;
    final n = double.tryParse(text);
    return n == null || n < 0 ? double.nan : n * _metersPer[widget.unit]!;
  }

  /// Null when left empty; -1 when it isn't a heart rate.
  int? get _bpm {
    final text = _heartRate.text.trim();
    if (text.isEmpty) return null;
    final n = int.tryParse(text);
    return n == null || n < 20 || n > 250 ? -1 : n;
  }

  String? get _timeError => switch (_seconds) {
    null when _time.text.trim().isEmpty => 'How long it took',
    null => 'Like 32:10 or 1:02:03',
    0 => 'How long it took',
    _ => null,
  };

  String? get _distanceError =>
      _meters?.isNaN ?? false ? 'A distance, like 5 or 3.1' : null;

  String? get _heartRateError => _bpm == -1 ? 'Beats a minute, like 150' : null;

  Future<void> _pickWhen() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _start.isAfter(now) ? now : _start,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_start),
    );
    if (time == null) return;
    setState(
      () => _start = DateTime(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    if (_timeError != null ||
        _distanceError != null ||
        _heartRateError != null) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final api = ref.read(apiClientProvider);
    final body = {
      'sport': _sport,
      'started_at': _start.toUtc().toIso8601String(),
      'utc_offset_s': _start.timeZoneOffset.inSeconds,
      'duration_s': _seconds,
      'distance_m': _meters,
      'heart_rate_avg': _bpm,
    };
    setState(() => _saving = true);
    try {
      final original = widget.original;
      if (original == null) {
        final added = await api.post('/activities', body);
        ref.invalidate(historyProvider);
        if (mounted) {
          // Its page, in the tab it was added from: …/activities/new → …/<id>
          final path = GoRouterState.of(context).uri.path;
          context.pushReplacement(
            path.replaceFirst(RegExp(r'new$'), '${added['id']}'),
          );
        }
      } else {
        await api.patch('/activities/${original.id}', body);
        ref.invalidate(historyProvider);
        ref.invalidate(activityProvider(original.id));
        if (mounted) context.pop();
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0 ? 'No signal: not saved.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final l10n = MaterialLocalizations.of(context);
    final unit = widget.unit;
    final seconds = _seconds;
    final meters = _meters;
    final speed =
        seconds != null && seconds > 0 && meters != null && !meters.isNaN
        ? rate(_sport, seconds, meters, unit)
        : null;
    final what = _sport == 'cycling' ? 'ride' : 'run';
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.original == null ? 'Add a $what' : 'Edit $what'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'running',
                    label: Text('Run'),
                    icon: Icon(Icons.directions_run),
                  ),
                  ButtonSegment(
                    value: 'cycling',
                    label: Text('Ride'),
                    icon: Icon(Icons.directions_bike),
                  ),
                ],
                selected: {_sport},
                onSelectionChanged: (s) => setState(() => _sport = s.first),
              ),
              const SizedBox(height: 16),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(
                  '${l10n.formatFullDate(_start).split(',').first}, '
                  '${l10n.formatMediumDate(_start)}',
                ),
                subtitle: Text(
                  'Started ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(_start))}',
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _pickWhen,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _time,
                keyboardType: TextInputType.datetime,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')),
                ],
                decoration: InputDecoration(
                  labelText: 'Time',
                  hintText: 'h:mm:ss or mm:ss',
                  errorText: _tried ? _timeError : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _distance,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                decoration: InputDecoration(
                  labelText: 'Distance (optional)',
                  suffixText: unit,
                  errorText: _distanceError,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _heartRate,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Average heart rate (optional)',
                  suffixText: 'bpm',
                  errorText: _tried ? _heartRateError : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (speed != null && speed.value != '–') ...[
                const SizedBox(height: 12),
                Text(
                  _sport == 'cycling'
                      ? '${speed.value} ${speed.label}'
                      : '${speed.value} /$unit',
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                child: Text(widget.original == null ? 'Add' : 'Save'),
              ),
              if (widget.original == null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'You can say how it felt once it\'s added.',
                    textAlign: TextAlign.center,
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
