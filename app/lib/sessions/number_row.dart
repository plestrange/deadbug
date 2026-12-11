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
    this.lowest = 0,
    this.onType,
  });

  final String label;
  final double? value;
  final double step;
  final String Function(double) format;
  final ValueChanged<double?> onChanged;
  final bool decimals;

  /// As far as − goes; null for no limit.
  final double? lowest;

  /// Tapping the number, if not to type a plain one.
  final VoidCallback? onType;

  Future<void> _type(BuildContext context) async => onType != null
      ? onType!()
      : await typeNumber(
          context,
          label: label,
          value: value,
          format: format,
          decimals: decimals,
          onChanged: onChanged,
        );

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
            onPressed: value == null || lowest != null && value! <= lowest!
                ? null
                : () =>
                      onChanged((value! - step).clamp(lowest ?? -99999, 99999)),
            icon: const Icon(Icons.remove),
          ),
          InkWell(
            onTap: () => _type(context),
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 96,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value == null ? '–' : format(value!),
                  style: text.displaySmall,
                ),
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

/// Ask for a number by typing it; empty clears it.
Future<void> typeNumber(
  BuildContext context, {
  required String label,
  required double? value,
  required String Function(double) format,
  required ValueChanged<double?> onChanged,
  bool decimals = false,
}) async {
  final controller = TextEditingController(
    text: value == null ? '' : format(value),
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

/// The workout screen's number: a card with a big value between round − and
/// + buttons, a hint such as "Target 10–12 · last time 12", and an optional
/// control beside the label (the weight's lb/kg switch). Tap the number to
/// type it. With [smallStep], smaller −1/+1 buttons sit inside the big ones,
/// which then say how much they change it (−5/+5).
class NumberCard extends StatelessWidget {
  const NumberCard({
    super.key,
    required this.label,
    required this.value,
    required this.step,
    required this.format,
    required this.onChanged,
    this.hint,
    this.unit,
    this.trailing,
    this.decimals = false,
    this.smallStep,
    this.lowerStep,
    this.footer,
    this.lowest = 0,
    this.stepFormat,
    this.onType,
  });

  final String label;
  final double? value;
  final double step;
  final double? smallStep;

  /// As far as − goes; null for no limit.
  final double? lowest;

  /// How the buttons say their amounts, if not with [format].
  final String Function(double)? stepFormat;

  /// Tapping the number, if not to type a plain one.
  final VoidCallback? onType;

  /// How far − goes, if not [step].
  final double? lowerStep;

  /// Under the number, in the card: e.g. the plates to load.
  final Widget? footer;
  final String Function(double) format;
  final ValueChanged<double?> onChanged;
  final String? hint;

  /// Shown small after the number, e.g. "lb".
  final String? unit;
  final Widget? trailing;
  final bool decimals;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final buttonStyle = IconButton.styleFrom(
      fixedSize: const Size(60, 60),
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      side: BorderSide(color: scheme.outlineVariant),
    );
    final small = smallStep;
    String amount(double n) => (stepFormat ?? format)(n);
    void add(double by) =>
        onChanged(((value ?? 0) + by).clamp(lowest ?? -99999, 99999));
    final canLower = lowest == null || value != null && value! > lowest!;
    Widget button({
      required String tooltip,
      required double by,
      required IconData icon,
      bool big = true,
    }) => IconButton.filledTonal(
      tooltip: tooltip,
      iconSize: 28,
      style: big
          ? buttonStyle
          : buttonStyle.copyWith(
              fixedSize: const WidgetStatePropertyAll(Size(48, 48)),
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
            ),
      onPressed: by < 0 && !canLower ? null : () => add(by),
      icon: small == null
          ? Icon(icon)
          : Text(
              '${by < 0 ? '−' : '+'}${amount(by.abs())}',
              style: (big ? text.titleMedium : text.titleSmall)?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(label, style: text.titleMedium),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    hint ?? '',
                    textAlign: trailing == null
                        ? TextAlign.end
                        : TextAlign.start,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                button(
                  tooltip: 'Less',
                  by: -(lowerStep ?? step),
                  icon: Icons.remove,
                ),
                if (small != null)
                  button(
                    tooltip: 'A little less',
                    by: -small,
                    icon: Icons.remove,
                    big: false,
                  ),
                Flexible(
                  child: InkWell(
                    onTap:
                        onType ??
                        () => typeNumber(
                          context,
                          label: label,
                          value: value,
                          format: format,
                          decimals: decimals,
                          onChanged: onChanged,
                        ),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: small == null ? 12 : 6,
                      ),
                      // Shrinks to fit beside four buttons: "102.5 lb".
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              value == null ? '–' : format(value!),
                              style: text.displayMedium?.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                            if (unit != null)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Text(
                                  unit!,
                                  style: text.titleLarge?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (small != null)
                  button(
                    tooltip: 'A little more',
                    by: small,
                    icon: Icons.add,
                    big: false,
                  ),
                button(tooltip: 'More', by: step, icon: Icons.add),
              ],
            ),
            ?footer,
          ],
        ),
      ),
    );
  }
}
