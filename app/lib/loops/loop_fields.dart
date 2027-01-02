import 'package:flutter/material.dart';

import '../activities/activity.dart' show metersFrom, metersTo;
import '../text_limits.dart';

/// The longest distance the API takes, in metres.
const loopMaxMeters = 1000000.0;

/// A distance to check and correct. It shows two decimals, but left alone it stays exact.
class DistanceField {
  DistanceField(this.exactM, this.unit)
    : controller = TextEditingController(
        text: metersTo(exactM, unit).toStringAsFixed(2),
      );

  final double exactM;
  final String unit;
  final TextEditingController controller;
  late final String _shown = metersTo(exactM, unit).toStringAsFixed(2);

  bool get changed => controller.text.trim() != _shown;

  /// In metres; null when it isn't a distance a loop can have.
  double? get meters {
    if (!changed) return exactM <= loopMaxMeters ? exactM : null;
    final n = double.tryParse(controller.text.trim().replaceAll(',', '.'));
    if (n == null) return null;
    final m = metersFrom(n, unit);
    return m > 0 && m <= loopMaxMeters ? m : null;
  }

  String? get error => meters != null
      ? null
      : 'A distance, like 3.1, up to '
            '${metersTo(loopMaxMeters, unit).floor()} $unit';
}

class LoopNameInput extends StatelessWidget {
  const LoopNameInput({
    super.key,
    required this.controller,
    required this.onChanged,
    this.error,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? error;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    inputFormatters: nameLimit,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(
      labelText: 'Name',
      errorText: error,
      errorMaxLines: 3,
    ),
    onChanged: onChanged,
  );
}

class LoopDistanceInput extends StatelessWidget {
  const LoopDistanceInput({
    super.key,
    required this.field,
    required this.onChanged,
    this.error,
    this.helper,
    this.autofocus = false,
  });

  final DistanceField field;
  final ValueChanged<String> onChanged;

  /// Shown instead of [DistanceField.error], if set.
  final String? error;
  final String? helper;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
    controller: field.controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: 'Distance',
      suffixText: field.unit,
      helperText: helper,
      errorText: error ?? field.error,
      errorMaxLines: 3,
    ),
    onChanged: onChanged,
  );
}
