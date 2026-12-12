import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'bands.dart';

/// A band's colour as a dot, outlined so black and silver show on any
/// background.
class BandSwatch extends StatelessWidget {
  const BandSwatch(this.colour, {super.key, this.size = 20});

  /// A palette name, e.g. 'green'.
  final String colour;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bandColours[colour] ?? Colors.grey,
      shape: BoxShape.circle,
      border: Border.all(
        color: Theme.of(context).colorScheme.outline,
        width: size > 24 ? 2 : 1,
      ),
    ),
  );
}

/// "● Green": a band's swatch and name; with [kind], "● Green mini loop".
class BandLabel extends StatelessWidget {
  const BandLabel(
    this.band, {
    super.key,
    this.kind,
    this.style,
    this.size = 16,
  });

  final Band band;
  final BandKind? kind;
  final TextStyle? style;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      BandSwatch(band.colour, size: size),
      SizedBox(width: size / 2),
      Flexible(
        child: Text(
          kind == null
              ? band.label
              : '${band.label} ${kindSingular(kind!.name).toLowerCase()}',
          style: style,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

/// The workout screen's band: lighter and heavier arrows either side of the
/// band's colour, like the weight's − and +. Tap the band to pick any.
class BandCard extends StatelessWidget {
  const BandCard({
    super.key,
    required this.bands,
    required this.kindId,
    required this.bandId,
    required this.onChanged,
    this.hint,
  });

  final Bands bands;
  final String kindId;
  final String? bandId;
  final ValueChanged<String> onChanged;

  /// e.g. "Target Green · last Blue"
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final band = bands.band(bandId);
    final lighter = bands.step(kindId, bandId, -1);
    final heavier = bands.step(kindId, bandId, 1);
    final buttonStyle = IconButton.styleFrom(
      fixedSize: const Size(60, 60),
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      side: BorderSide(color: scheme.outlineVariant),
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
                // Which bands to pick up: "Mini loops".
                Text(
                  bands.kind(kindId)?.name ?? 'Band',
                  style: text.titleMedium,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    hint ?? '',
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Lighter',
                  iconSize: 32,
                  style: buttonStyle,
                  onPressed: lighter == null
                      ? null
                      : () => onChanged(lighter.id),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      final picked = await pickBand(
                        context,
                        bands.kind(kindId),
                        current: bandId,
                      );
                      if (picked != null) onChanged(picked);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Center(
                        child: band == null
                            ? Text('–', style: text.displayMedium)
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                child: BandLabel(
                                  band,
                                  size: 32,
                                  style: text.headlineLarge?.copyWith(
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Heavier',
                  iconSize: 32,
                  style: buttonStyle,
                  onPressed: heavier == null
                      ? null
                      : () => onChanged(heavier.id),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Choose a band from [kind], lightest first. With [allowNone], "No band" is
/// offered too, and returns ''.
Future<String?> pickBand(
  BuildContext context,
  BandKind? kind, {
  String? current,
  bool allowNone = false,
  String? title,
}) {
  final bands = kind?.live ?? [];
  return showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title ?? kind?.name ?? 'Band'),
      children: [
        if (bands.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Text(
              'No bands in this set yet. Add them on the Bands screen.',
            ),
          ),
        if (allowNone)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Row(
              children: [
                const SizedBox(width: 20, child: Icon(Icons.block, size: 18)),
                const SizedBox(width: 12),
                const Expanded(child: Text('No band set')),
                if (current == null) const Icon(Icons.check, size: 20),
              ],
            ),
          ),
        for (final b in bands)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, b.id),
            child: Row(
              children: [
                BandSwatch(b.colour),
                const SizedBox(width: 12),
                Expanded(child: Text(b.label)),
                if (b.id == current) const Icon(Icons.check, size: 20),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Choose a set of bands for an exercise; "Edit bands…" opens the Bands
/// screen and asks again after.
Future<String?> pickBandKind(BuildContext context, {String? current}) async {
  const edit = '\u0000edit';
  final container = ProviderScope.containerOf(context);
  while (true) {
    final kinds = (await container.read(bandsProvider.future)).live;
    if (!context.mounted) return null;
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which bands?'),
        children: [
          for (final k in kinds)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, k.id),
              child: Row(
                children: [
                  Expanded(child: Text(k.name)),
                  for (final b in k.live.take(6))
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: BandSwatch(b.colour, size: 14),
                    ),
                  if (k.id == current)
                    const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Icon(Icons.check, size: 20),
                    ),
                ],
              ),
            ),
          const Divider(),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, edit),
            child: const Text('Edit bands…'),
          ),
        ],
      ),
    );
    if (picked != edit) return picked;
    if (!context.mounted) return null;
    await context.push('/bands');
    if (!context.mounted) return null;
  }
}
