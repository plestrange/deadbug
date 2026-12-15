import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bands/band_widgets.dart';
import '../bands/bands.dart';
import '../bands/resistance_widgets.dart';
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../providers.dart';
import '../weights/bodyweight.dart';
import 'draft.dart';
import '../text_limits.dart';

/// Edit one exercise's targets. Returns true if anything was saved.
/// [needsHoldTime] asks for a timed hold's seconds, which the workout timer
/// needs to count it down.
Future<bool> editEntry(
  BuildContext context,
  EntryDraft entry, {
  bool needsHoldTime = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => _EntryDialog(entry, needsHoldTime: needsHoldTime),
    ) ??
    false;

class _EntryDialog extends ConsumerStatefulWidget {
  const _EntryDialog(this.entry, {required this.needsHoldTime});

  final EntryDraft entry;
  final bool needsHoldTime;

  @override
  ConsumerState<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends ConsumerState<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  late bool _reps = widget.entry.tracksReps;
  late bool _duration = widget.entry.tracksDuration;
  late bool _weight = widget.entry.tracksWeight;
  late String? _weightUnit = widget.entry.targetWeightUnit;
  late final _targetWeight = TextEditingController(text: _savedWeight);
  String get _savedWeight => switch (widget.entry.targetWeight) {
    null => '',
    final w => formatWeight(w.abs(), '').trim(),
  };
  late String? _resistance = widget.entry.resistance;
  late bool _assisted = (widget.entry.targetWeight ?? 0) < 0;
  late String? _bandKindId = widget.entry.bandKindId;
  late bool _band = widget.entry.tracksBand;
  late String? _targetBand = widget.entry.targetBandId;
  late String _sides = widget.entry.sides;
  late final _targetReps = _text(widget.entry.targetReps);
  late final _targetRepsMax = _text(widget.entry.targetRepsMax);
  late final _targetDuration = _text(widget.entry.targetDurationS);
  late final _notes = TextEditingController(text: widget.entry.notes);

  static TextEditingController _text(int? value) =>
      TextEditingController(text: value?.toString() ?? '');

  static int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  void _save() {
    if (!_form.currentState!.validate()) return;
    final e = widget.entry
      ..tracksReps = _reps
      ..tracksDuration = _duration
      ..sides = _sides
      ..targetReps = _reps ? _int(_targetReps) : null
      ..targetRepsMax = _reps ? _int(_targetRepsMax) : null
      ..targetDurationS = _duration ? _int(_targetDuration) : null
      ..tracksWeight = _weight
      ..targetWeight = _weight ? _target : null
      ..targetWeightUnit = _unit
      ..tracksBand = _band
      ..targetBandId = _band ? _targetBand : null
      ..bandKindId = _bandKindId
      ..resistance = _resistance
      ..notes = _notes.text;
    if (e.targetRepsMax != null && e.targetReps == null) {
      e.targetReps = e.targetRepsMax;
      e.targetRepsMax = null;
    }
    Navigator.pop(context, true);
  }

  /// Below zero is assistance, on a bodyweight lift.
  double? get _target {
    final n = double.tryParse(_targetWeight.text);
    return n != null && n > 0 && _assisted && _resistance == loadedBodyweight
        ? -n
        : n;
  }

  /// The unit for this target: as set before, else the account default.
  String get _unit =>
      _weightUnit ??
      (ref.read(meProvider).value?['default_weight_unit'] as String?) ??
      'lb';

  /// Start with [resistance]. A target weight is only for the one it was set
  /// with.
  void _startWith(String resistance) => setState(() {
    if (resistance == _resistance) return;
    _resistance = resistance;
    _weight = isWeighted(resistance);
    _band = resistance == 'band';
    _targetWeight.text = resistance == widget.entry.resistance
        ? _savedWeight
        : '';
  });

  Widget _number(
    TextEditingController controller,
    String label, {
    String? Function(int?)? check,
  }) => SizedBox(
    width: 120,
    child: TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label, errorMaxLines: 2),
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      validator: (_) => check?.call(_int(controller)),
    ),
  );

  /// The band this workout starts at; with none, last time's.
  Widget _targetBandTile() {
    final bands = ref.watch(knownBandsProvider);
    final band = bands.band(_targetBand);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Target band'),
      subtitle: band == null
          ? const Text('None: starts at last time\'s')
          : Align(
              alignment: Alignment.centerLeft,
              child: BandLabel(band, kind: bands.kindOf(_targetBand)),
            ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final kind = await bandKindFor(context, bands, kindId: _bandKindId);
        if (kind == null || !mounted) return;
        _bandKindId = kind;
        final picked = await pickBand(
          context,
          bands.kind(kind),
          current: _targetBand,
          allowNone: true,
          title: 'Target band: ${bands.kind(kind)?.name ?? 'Band'}',
        );
        if (picked == null) return;
        setState(() => _targetBand = picked.isEmpty ? null : picked);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(meProvider); // load the default unit
    return AlertDialog(
      title: Text(widget.entry.exerciseName),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Reps'),
                  value: _reps,
                  onChanged: (v) => setState(() => _reps = v!),
                ),
                if (_reps)
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      _number(_targetReps, 'Reps'),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('to'),
                      ),
                      _number(
                        _targetRepsMax,
                        'Max (optional)',
                        check: (max) {
                          final min = _int(_targetReps);
                          return max != null && min != null && max < min
                              ? 'Below $min'
                              : null;
                        },
                      ),
                    ],
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  // With reps, the seconds are a hold in each one.
                  title: Text(_reps ? 'Hold each rep' : 'Timed hold'),
                  value: _duration,
                  onChanged: (v) => setState(() => _duration = v!),
                ),
                if (_duration)
                  _number(
                    _targetDuration,
                    _reps ? 'Seconds each rep' : 'Seconds',
                    check: (seconds) =>
                        widget.needsHoldTime && !_reps && (seconds ?? 0) == 0
                        ? 'Needed for the timer'
                        : null,
                  ),
                if (widget.entry.resistances.isEmpty)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Weight'),
                    value: _weight,
                    onChanged: (v) => setState(() => _weight = v!),
                  )
                else ...[
                  const SizedBox(height: 8),
                  Text(
                    'Starts with',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  ResistanceChips(
                    offered: widget.entry.resistances,
                    selected: _resistance,
                    onSelected: _startWith,
                  ),
                ],
                if (_weight && _resistance == loadedBodyweight)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: AddedOrAssisted(
                      assisted: _assisted,
                      onChanged: (a) => setState(() => _assisted = a),
                    ),
                  ),
                if (_weight)
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 120,
                        child: TextFormField(
                          controller: _targetWeight,
                          decoration: const InputDecoration(
                            labelText: 'Target (optional)',
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'^\d{0,5}(\.\d{0,2})?'),
                            ),
                          ],
                        ),
                      ),
                      for (final unit in ['kg', 'lb'])
                        ChoiceChip(
                          label: Text(unit),
                          selected: _unit == unit,
                          onSelected: (_) => setState(() => _weightUnit = unit),
                        ),
                    ],
                  ),
                if (widget.entry.resistances.isNotEmpty) ...[
                  if (_band) _targetBandTile(),
                ] else if (widget.entry.bandKindId != null) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Band'),
                    value: _band,
                    onChanged: (v) => setState(() => _band = v!),
                  ),
                  if (_band) _targetBandTile(),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in [
                      'both_together',
                      'each_side',
                      'alternating',
                    ])
                      ChoiceChip(
                        label: Text(sidesLabel(s)),
                        selected: _sides == s,
                        onSelected: (_) => setState(() => _sides = s),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  inputFormatters: textLimit,
                  controller: _notes,
                  decoration: const InputDecoration(
                    labelText: 'Note for this workout',
                    hintText: 'e.g. Keep knee soft',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Done')),
      ],
    );
  }
}
