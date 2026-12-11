import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'weights.dart';

/// "45 lb bar · each side: 45 + 25": how to load [weight] lb. After a set,
/// also what to change from what's already on the bar: "Add 25 each side".
/// Tap to switch bars, which sticks for this exercise.
class PlateLine extends ConsumerWidget {
  const PlateLine({
    super.key,
    required this.exerciseId,
    required this.weight,
    this.lifted = const [],
  });

  final String exerciseId;
  final double weight;

  /// The weights lifted so far this workout, in lb, oldest first.
  final List<double> lifted;

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    List<double> bars,
    double current,
  ) async {
    final bar = await showDialog<double>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which bar?'),
        children: [
          for (final b in bars)
            ListTile(
              title: Text('${plainNumber(b)} lb'),
              trailing: b == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, b),
            ),
        ],
      ),
    );
    if (bar != null) {
      await ref.read(barsProvider.notifier).choose(exerciseId, bar);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(weightSettingsProvider).value ?? const WeightSettings();
    final chosen = ref.watch(barsProvider)[exerciseId];
    final bar = settings.bars.contains(chosen) ? chosen! : settings.bars.first;
    final loaded = loadedAfter(lifted, bar, settings.plates);
    final load = reloadFor(weight, bar, settings.plates, loaded);
    final change = lifted.isEmpty || load == null
        ? null
        : plateChange(loaded, load.side);
    final name = '${plainNumber(bar)} lb bar';
    final label = load == null
        ? 'Lighter than the $name'
        : [
            load.side.isEmpty
                ? 'Just the $name'
                : '$name · each side: ${load.sideLabel}',
            if ((load.total - weight).abs() > 0.001)
              '(${plainNumber(load.total)} lb)',
          ].join(' ');
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: settings.bars.length < 2
          ? null
          : () => _pick(context, ref, settings.bars, bar),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Column(
                children: [
                  if (change != null)
                    Text(
                      change,
                      textAlign: TextAlign.center,
                      style: text.titleMedium?.copyWith(color: scheme.primary),
                    ),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: change == null
                        ? text.titleMedium
                        : text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                  ),
                ],
              ),
            ),
            if (settings.bars.length > 1)
              Icon(Icons.arrow_drop_down, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
