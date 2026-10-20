import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A number with big − and + buttons. Tap the number to type it.
class NumberRow extends StatelessWidget {
  const NumberRow({
    super.key,
    required this.label,
    required this.value,
    required this.step,
    required this.format,
    required this.onChanged,
    this.decimals = false,
  });

  final String label;
  final double? value;
  final double step;
  final String Function(double) format;
  final ValueChanged<double?> onChanged;
  final bool decimals;

  Future<void> _type(BuildContext context) async {
    final controller = TextEditingController(
      text: value == null ? '' : format(value!),
    );
    final typed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.numberWithOptions(decimal: decimals),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              decimals ? RegExp(r'^\d{0,5}(\.\d{0,2})?') : RegExp(r'^\d{0,5}'),
            ),
          ],
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (typed != null) onChanged(double.tryParse(typed));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.titleMedium)),
          IconButton.filledTonal(
            iconSize: 32,
            onPressed: value == null || value! <= 0
                ? null
                : () => onChanged((value! - step).clamp(0, 99999)),
            icon: const Icon(Icons.remove),
          ),
          InkWell(
            onTap: () => _type(context),
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 96,
              child: Text(
                value == null ? '–' : format(value!),
                textAlign: TextAlign.center,
                style: text.displaySmall,
              ),
            ),
          ),
          IconButton.filledTonal(
            iconSize: 32,
            onPressed: () => onChanged((value ?? 0) + step),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}
