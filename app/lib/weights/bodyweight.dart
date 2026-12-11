import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'weights.dart';

/// Whether a bodyweight lift's weight is added or helps.
class AddedOrAssisted extends StatelessWidget {
  const AddedOrAssisted({
    super.key,
    required this.assisted,
    required this.onChanged,
  });

  final bool assisted;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: true, label: Text('Assisted')),
      ButtonSegment(value: false, label: Text('Added')),
    ],
    selected: {assisted},
    onSelectionChanged: (s) => onChanged(s.single),
  );
}

/// Ask for a bodyweight lift's weight: added, or below zero, assistance.
/// Empty is plain bodyweight.
Future<void> typeBodyweight(
  BuildContext context, {
  required double value,
  required ValueChanged<double> onChanged,
}) async {
  final typed = await showDialog<double>(
    context: context,
    builder: (context) => _BodyweightDialog(value),
  );
  if (typed != null) onChanged(typed);
}

class _BodyweightDialog extends StatefulWidget {
  const _BodyweightDialog(this.value);

  final double value;

  @override
  State<_BodyweightDialog> createState() => _BodyweightDialogState();
}

class _BodyweightDialogState extends State<_BodyweightDialog> {
  late bool _assisted = widget.value < 0;
  late final _text = TextEditingController(
    text: widget.value == 0 ? '' : plainNumber(widget.value.abs()),
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final n = double.tryParse(_text.text) ?? 0;
    Navigator.pop(context, _assisted && n > 0 ? -n : n);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Weight'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AddedOrAssisted(
          assisted: _assisted,
          onChanged: (a) => setState(() => _assisted = a),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d{0,5}(\.\d{0,2})?')),
          ],
          decoration: const InputDecoration(hintText: 'Just bodyweight'),
          onSubmitted: (_) => _save(),
        ),
      ],
    ),
    actions: [FilledButton(onPressed: _save, child: const Text('OK'))],
  );
}
