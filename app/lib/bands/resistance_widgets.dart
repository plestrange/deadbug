import 'package:flutter/material.dart';

import '../models/resistance.dart';
import 'band_widgets.dart';
import 'bands.dart';

/// Buttons for what an exercise is done with. With [usual], only those and the
/// one in use show at first; the rest are under More.
class ResistanceChips extends StatefulWidget {
  const ResistanceChips({
    super.key,
    required this.offered,
    required this.selected,
    required this.onSelected,
    this.usual,
  });

  final List<String> offered;
  final String? selected;
  final Set<String?>? usual;
  final ValueChanged<String> onSelected;

  @override
  State<ResistanceChips> createState() => _ResistanceChipsState();
}

class _ResistanceChipsState extends State<ResistanceChips> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final usual = widget.usual;
    final shown = [
      for (final r in widget.offered)
        if (_all || usual == null || r == widget.selected || usual.contains(r))
          r,
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final r in shown)
          ChoiceChip(
            label: Text(resistanceLabel(r)),
            showCheckmark: false,
            selected: r == widget.selected,
            onSelected: (_) => widget.onSelected(r),
          ),
        if (shown.length < widget.offered.length)
          ActionChip(
            label: const Text('More'),
            onPressed: () => setState(() => _all = true),
          ),
      ],
    );
  }
}

/// The set of bands to use: the exercise's own ([kindId]), else the one
/// [lastBandId] is from, else your only set, else ask. Null if not picked.
Future<String?> bandKindFor(
  BuildContext context,
  Bands bands, {
  String? kindId,
  String? lastBandId,
}) async =>
    kindId ??
    bands.kindOf(lastBandId)?.id ??
    (bands.live.length == 1
        ? bands.live.single.id
        : await pickBandKind(context));
