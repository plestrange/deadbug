/// Choosing what to plan: one of your workouts, or a run or ride with an
/// optional distance or time.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'plan.dart';

/// Ask what to add. Returns null if cancelled.
Future<Planned?> pickPlanned(BuildContext context) =>
    showModalBottomSheet<Planned>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const _PlannedPicker(),
    );

class _PlannedPicker extends ConsumerWidget {
  const _PlannedPicker();

  Future<void> _cardio(BuildContext context, PlanKind kind) async {
    final planned = await askTarget(context, kind);
    if (planned != null && context.mounted) Navigator.pop(context, planned);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workouts = ref.watch(workoutsProvider);
    final text = Theme.of(context).textTheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListView(
        controller: scroll,
        children: [
          ListTile(
            leading: const Icon(Icons.directions_run),
            title: const Text('Run'),
            subtitle: const Text('With a distance or time, if you like'),
            onTap: () => _cardio(context, PlanKind.running),
          ),
          ListTile(
            leading: const Icon(Icons.directions_bike),
            title: const Text('Ride'),
            subtitle: const Text('With a distance or time, if you like'),
            onTap: () => _cardio(context, PlanKind.cycling),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Workouts', style: text.titleSmall),
          ),
          ...switch (workouts) {
            AsyncData(:final value) when value.isEmpty => [
              const ListTile(title: Text('No workouts yet')),
            ],
            AsyncData(:final value) || AsyncLoading(:final value?) => [
              for (final w in value)
                ListTile(
                  leading: const Icon(Icons.fitness_center),
                  title: Text(w.name),
                  subtitle: w.folder == null ? null : Text(w.folder!.name),
                  onTap: () => Navigator.pop(
                    context,
                    Planned.workout(
                      PlannedWorkout(
                        id: w.id,
                        name: w.name,
                        versionIds: [w.id],
                      ),
                    ),
                  ),
                ),
            ],
            AsyncError(:final error) => [ListTile(title: Text('$error'))],
            _ => [
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          },
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

enum _TargetBy { none, distance, time }

/// Ask for a run's or ride's target. Returns null if cancelled.
Future<Planned?> askTarget(
  BuildContext context,
  PlanKind kind, {
  Planned? current,
}) => showDialog<Planned>(
  context: context,
  builder: (context) => _TargetDialog(kind: kind, current: current),
);

class _TargetDialog extends ConsumerStatefulWidget {
  const _TargetDialog({required this.kind, this.current});

  final PlanKind kind;
  final Planned? current;

  @override
  ConsumerState<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends ConsumerState<_TargetDialog> {
  late var _by = widget.current?.targetDistanceM != null
      ? _TargetBy.distance
      : widget.current?.targetDurationS != null
      ? _TargetBy.time
      : _TargetBy.none;
  final _number = TextEditingController();
  String? _error;

  static const _metersPer = {'mi': 1609.344, 'km': 1000.0};

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    if (c?.targetDurationS case final s?) _number.text = '${(s / 60).round()}';
    // Distance is filled in once the unit is known, in build.
  }

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _save(String unit) {
    if (_by == _TargetBy.none) {
      Navigator.pop(context, Planned.cardio(widget.kind));
      return;
    }
    final n = double.tryParse(_number.text.trim().replaceAll(',', '.'));
    if (n == null || n <= 0) {
      setState(() => _error = 'Enter a number above 0');
      return;
    }
    Navigator.pop(
      context,
      _by == _TargetBy.distance
          ? Planned.cardio(widget.kind, targetDistanceM: n * _metersPer[unit]!)
          : Planned.cardio(widget.kind, targetDurationS: (n * 60).round()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    if (_number.text.isEmpty && widget.current?.targetDistanceM != null) {
      final n = widget.current!.targetDistanceM! / _metersPer[unit]!;
      _number.text = n == n.roundToDouble()
          ? '${n.round()}'
          : n.toStringAsFixed(1);
    }
    final name = widget.kind == PlanKind.running ? 'Run' : 'Ride';
    return AlertDialog(
      title: Text(name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<_TargetBy>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _TargetBy.none, label: Text('No target')),
              ButtonSegment(value: _TargetBy.distance, label: Text('Distance')),
              ButtonSegment(value: _TargetBy.time, label: Text('Time')),
            ],
            selected: {_by},
            onSelectionChanged: (s) => setState(() {
              _by = s.single;
              _number.clear();
              _error = null;
            }),
          ),
          if (_by != _TargetBy.none) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _number,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: InputDecoration(
                labelText: _by == _TargetBy.distance ? 'Distance' : 'Time',
                suffixText: _by == _TargetBy.distance ? unit : 'min',
                errorText: _error,
              ),
              onSubmitted: (_) => _save(unit),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: () => _save(unit), child: const Text('OK')),
      ],
    );
  }
}
