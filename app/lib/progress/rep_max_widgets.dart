/// Rep maxes: a lift's table of the heaviest weight for each rep count, the
/// dialog for adding one by hand, and the screen listing every lift's.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../editor/draft.dart' show formatLift, formatWeight;
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../providers.dart';
import '../screens/common.dart';
import '../weights/bodyweight.dart';
import 'progress.dart';

/// "Rep maxes": one row per rep count done. A logged one opens its workout;
/// one added by hand opens for changing.
class RepMaxTable extends ConsumerWidget {
  const RepMaxTable(this.progress, this.line, {super.key});

  /// The whole exercise, and the [line] this table is for.
  final ExerciseProgress progress;
  final ExerciseProgress line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (line.repMaxes.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final l10n = MaterialLocalizations.of(context);
    final unit = line.weightUnit ?? 'lb';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            progress.hasLines
                ? 'Rep maxes · ${line.resistanceName}'
                : 'Rep maxes',
            style: text.titleMedium,
          ),
          for (final r in line.repMaxes)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: SizedBox(
                width: 56,
                child: Text(
                  r.reps == 1 ? '1 rep' : '${r.reps} reps',
                  style: text.bodyLarge,
                ),
              ),
              title: Text(
                formatLift(line.resistance, r.weight, unit),
                style: text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              subtitle: Text(
                r.addedByHand
                    ? '${l10n.formatShortDate(r.on)} · added'
                    : l10n.formatShortDate(r.on),
                style: text.bodySmall?.copyWith(color: muted),
              ),
              trailing: Icon(
                r.addedByHand ? Icons.edit_outlined : Icons.chevron_right,
                size: 20,
              ),
              onTap: r.addedByHand
                  ? () => showRepMaxDialog(
                      context,
                      progress: progress,
                      resistance: line.resistance,
                      unit: unit,
                      existing: r,
                    )
                  : () => context.go('/history/${r.sessionId}'),
            ),
        ],
      ),
    );
  }
}

/// "+ Add a max", for a lift done with a weight.
class AddMaxButton extends ConsumerWidget {
  const AddMaxButton(this.progress, {super.key});

  final ExerciseProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercise = ref.watch(exerciseProvider(progress.exerciseId)).value;
    if (exercise == null ||
        weightedChoices(exercise).isEmpty && !_plainWeight(exercise)) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('Add a max'),
        onPressed: () => showRepMaxDialog(context, progress: progress),
      ),
    );
  }
}

/// What a max can be lifted with: the exercise's weighted resistances.
List<String> weightedChoices(Exercise exercise) => [
  for (final r in exercise.resistances)
    if (isWeighted(r)) r,
];

bool _plainWeight(Exercise e) => e.resistances.isEmpty && e.tracksWeight;

/// Add a max by hand, or change or delete [existing]. For an exercise with a
/// choice, [resistance] picks what it was done with; otherwise the one used
/// most.
Future<void> showRepMaxDialog(
  BuildContext context, {
  required ExerciseProgress progress,
  String? resistance,
  String? unit,
  RepMaxRow? existing,
}) => showDialog(
  context: context,
  builder: (context) => _RepMaxDialog(
    progress: progress,
    resistance: resistance,
    unit: unit,
    existing: existing,
  ),
);

class _RepMaxDialog extends ConsumerStatefulWidget {
  const _RepMaxDialog({
    required this.progress,
    this.resistance,
    this.unit,
    this.existing,
  });

  final ExerciseProgress progress;
  final String? resistance;
  final String? unit;
  final RepMaxRow? existing;

  @override
  ConsumerState<_RepMaxDialog> createState() => _RepMaxDialogState();
}

class _RepMaxDialogState extends ConsumerState<_RepMaxDialog> {
  late final _reps = TextEditingController(
    text: widget.existing == null ? '' : '${widget.existing!.reps}',
  );
  late final _weight = TextEditingController(
    text: widget.existing == null
        ? ''
        : formatWeight(widget.existing!.weight.abs(), '').trim(),
  );
  late DateTime _on = widget.existing?.on ?? DateUtils.dateOnly(DateTime.now());
  late String? _resistance = widget.resistance;
  late bool _assisted = (widget.existing?.weight ?? 0) < 0;
  bool get _loaded => _resistance == loadedBodyweight;
  String? _unit;
  String? _repsError;
  String? _weightError;
  bool _busy = false;

  @override
  void dispose() {
    _reps.dispose();
    _weight.dispose();
    super.dispose();
  }

  /// The type with the most workouts, else the exercise's usual one.
  String? _mostUsed(List<String> choices, Exercise exercise) {
    final used = [
      for (final l in widget.progress.weightLines)
        if (choices.contains(l.resistance)) l,
    ]..sort((a, b) => b.points.length.compareTo(a.points.length));
    if (used.isNotEmpty) return used.first.resistance;
    if (choices.contains(exercise.defaultResistance)) {
      return exercise.defaultResistance;
    }
    return choices.first;
  }

  Future<void> _save(Exercise exercise) async {
    final reps = int.tryParse(_reps.text.trim());
    final typed = _weight.text.trim().replaceAll(',', '.');
    final weight = typed.isEmpty && _loaded ? 0.0 : double.tryParse(typed);
    setState(() {
      _repsError = reps == null || reps < 1 || reps > 20
          ? 'From 1 to 20'
          : null;
      // Plain bodyweight is none added.
      _weightError = weight == null || weight <= 0 && !_loaded
          ? 'Above 0'
          : null;
    });
    if (_repsError != null || _weightError != null) return;
    await _run(
      () => saveRepMax(
        ref,
        id: widget.existing?.repMaxId,
        exerciseId: widget.progress.exerciseId,
        resistance: exercise.resistances.isEmpty ? null : _resistance,
        reps: reps!,
        weight: _loaded && _assisted && weight! > 0 ? -weight : weight!,
        weightUnit: _unit!,
        on: _on,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Couldn't save: $e")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercise = ref
        .watch(exerciseProvider(widget.progress.exerciseId))
        .value;
    _unit ??= widget.unit ?? ref.watch(weightUnitProvider).value;
    if (exercise == null || _unit == null) {
      return const AlertDialog(
        content: SizedBox(
          height: 80,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final choices = weightedChoices(exercise);
    if (choices.isNotEmpty) _resistance ??= _mostUsed(choices, exercise);
    final l10n = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add a max' : 'Change max'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (choices.length > 1 && widget.existing == null) ...[
              DropdownButtonFormField<String>(
                initialValue: _resistance,
                decoration: const InputDecoration(labelText: 'Done with'),
                items: [
                  for (final r in choices)
                    DropdownMenuItem(value: r, child: Text(resistanceLabel(r))),
                ],
                onChanged: (r) => setState(() => _resistance = r),
              ),
              const SizedBox(height: 12),
            ],
            if (_loaded) ...[
              AddedOrAssisted(
                assisted: _assisted,
                onChanged: (a) => setState(() => _assisted = a),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _reps,
                    autofocus: widget.existing == null,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: 'Reps',
                      errorText: _repsError,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _weight,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Weight',
                      errorText: _weightError,
                      suffix: GestureDetector(
                        onTap: () =>
                            setState(() => _unit = _unit == 'lb' ? 'kg' : 'lb'),
                        child: Text(_unit!),
                      ),
                    ),
                    onSubmitted: (_) => _save(exercise),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text(l10n.formatShortDate(_on)),
              subtitle: const Text('When you lifted it'),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _on,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                );
                if (picked != null) setState(() => _on = picked);
              },
            ),
          ],
        ),
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(
                    () => deleteRepMax(
                      ref,
                      widget.existing!.repMaxId!,
                      widget.progress.exerciseId,
                    ),
                  ),
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _save(exercise),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Every lift with a max, the most recently set first; tap one for its page.
class RepMaxesScreen extends ConsumerWidget {
  const RepMaxesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final maxes = ref.watch(repMaxesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Rep maxes')),
      body: AsyncBody(
        value: maxes,
        onRetry: () => ref.invalidate(repMaxesProvider),
        builder: (lifts) => lifts.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Log a lift with a weight, or add a max on its '
                    'Progress page, to see it here.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(repMaxesProvider.future),
                child: PageColumn(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: lifts.length,
                    itemBuilder: (context, i) => _LiftCard(lifts[i]),
                  ),
                ),
              ),
      ),
    );
  }
}

class _LiftCard extends StatelessWidget {
  const _LiftCard(this.lift);

  final ExerciseRepMaxes lift;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/progress/${lift.exerciseId}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lift.name, style: text.titleMedium),
              for (final line in lift.lines) ...[
                if (lift.lines.length > 1 && line.resistance != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      resistanceLabel(line.resistance!),
                      style: text.labelMedium?.copyWith(color: muted),
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final r in line.rows)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${r.reps}RM ${formatLift(line.resistance, r.weight, line.weightUnit)}',
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
