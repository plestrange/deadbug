import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../sessions/session.dart' show newId;
import 'band_widgets.dart';
import 'bands.dart';
import '../text_limits.dart';

/// Your sets of bands, each lightest first: add, rename, reorder or remove.
/// Saved together, like the weekly plan.
class BandsScreen extends ConsumerStatefulWidget {
  const BandsScreen({super.key});

  @override
  ConsumerState<BandsScreen> createState() => _BandsScreenState();
}

class _Draft {
  _Draft(this.id, this.name, this.bands);

  final String id;
  String name;
  final List<Band> bands;
}

class _BandsScreenState extends ConsumerState<BandsScreen> {
  /// What's being edited; null until the bands have loaded.
  List<_Draft>? _kinds;
  var _changed = false;
  var _saving = false;

  void _edit(VoidCallback change) => setState(() {
    change();
    _changed = true;
  });

  Future<void> _addKind() async {
    final name = await _askName(context, title: 'New set of bands');
    if (name == null) return;
    _edit(() => _kinds!.add(_Draft(newId(), name, [])));
  }

  Future<void> _rename(_Draft kind) async {
    final name = await _askName(
      context,
      title: 'Rename set',
      current: kind.name,
    );
    if (name != null) _edit(() => kind.name = name);
  }

  Future<void> _addBand(_Draft kind) async {
    final band = await _editBand(context, null);
    if (band != null) _edit(() => kind.bands.add(band));
  }

  Future<void> _changeBand(_Draft kind, int index) async {
    final band = await _editBand(context, kind.bands[index]);
    if (band == null) return;
    _edit(() {
      if (band.removed) {
        kind.bands.removeAt(index);
      } else {
        kind.bands[index] = band;
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await ref.read(bandsProvider.notifier).save([
      for (final k in _kinds!) BandKind(id: k.id, name: k.name, bands: k.bands),
    ]);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    _changed = false;
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final loaded = ref.watch(bandsProvider);
    if (_kinds == null && loaded.hasValue) {
      _kinds = [
        for (final k in loaded.requireValue.live)
          _Draft(k.id, k.name, k.live.toList()),
      ];
    }
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final kinds = _kinds;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await _discard(context) && context.mounted) {
          setState(() => _changed = false);
          context.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Bands'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: _changed && !_saving ? _save : null,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
          ],
        ),
        body: kinds == null
            ? Center(
                child: loaded.hasError
                    ? const Text('Couldn\'t load your bands.')
                    : const CircularProgressIndicator(),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    children: [
                      Text(
                        'Each set lightest first. A colour only ranks a band '
                        'within its set. Drag to reorder; tap a band to '
                        'change it.',
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final kind in kinds) ...[
                        _KindHeader(
                          name: kind.name,
                          onRename: () => _rename(kind),
                          onRemove: () => _edit(() => kinds.remove(kind)),
                          onAdd: () => _addBand(kind),
                        ),
                        if (kind.bands.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              'No bands yet',
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ReorderableListView(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: false,
                          onReorderItem: (from, to) => _edit(
                            () => kind.bands.insert(
                              to,
                              kind.bands.removeAt(from),
                            ),
                          ),
                          children: [
                            for (final (i, band) in kind.bands.indexed)
                              Card(
                                key: ValueKey(band.id),
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  leading: BandSwatch(band.colour, size: 24),
                                  title: Text(band.label),
                                  subtitle: i == 0
                                      ? const Text('Lightest')
                                      : i == kind.bands.length - 1
                                      ? const Text('Heaviest')
                                      : null,
                                  onTap: () => _changeBand(kind, i),
                                  trailing: ReorderableDragStartListener(
                                    index: i,
                                    child: const Padding(
                                      padding: EdgeInsets.all(8),
                                      child: Icon(Icons.drag_handle),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _addKind,
                        icon: const Icon(Icons.add),
                        label: const Text('Add a set of bands'),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _KindHeader extends StatelessWidget {
  const _KindHeader({
    required this.name,
    required this.onRename,
    required this.onRemove,
    required this.onAdd,
  });

  final String name;
  final VoidCallback onRename;
  final VoidCallback onRemove;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(name, style: Theme.of(context).textTheme.titleMedium),
        ),
        IconButton(
          tooltip: 'Add a band to $name',
          icon: const Icon(Icons.add),
          onPressed: onAdd,
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (v) => v == 'rename' ? onRename() : onRemove(),
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'rename', child: Text('Rename')),
            PopupMenuItem(value: 'remove', child: Text('Remove set')),
          ],
        ),
      ],
    ),
  );
}

Future<bool> _discard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your bands stay as they were.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> _askName(
  BuildContext context, {
  required String title,
  String? current,
}) async {
  final controller = TextEditingController(text: current);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        inputFormatters: nameLimit,
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'e.g. Mini loops'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('OK'),
        ),
      ],
    ),
  );
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// Add a band, or change [band]: its colour and an optional note. Returns
/// the band, one marked removed to take it out, or null to leave it.
Future<Band?> _editBand(BuildContext context, Band? band) => showDialog<Band>(
  context: context,
  builder: (context) => _BandDialog(band: band),
);

class _BandDialog extends StatefulWidget {
  const _BandDialog({this.band});

  final Band? band;

  @override
  State<_BandDialog> createState() => _BandDialogState();
}

class _BandDialogState extends State<_BandDialog> {
  late String? _colour = widget.band?.colour;
  late final _note = TextEditingController(text: widget.band?.note);

  Band _band({bool removed = false}) {
    final note = _note.text.trim();
    return Band(
      id: widget.band?.id ?? newId(),
      colour: _colour!,
      note: note.isEmpty ? null : note,
      removed: removed,
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.band == null ? 'Add a band' : 'Change band'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final colour in bandColours.keys)
                ChoiceChip(
                  avatar: BandSwatch(colour, size: 18),
                  label: Text(capitalised(colour)),
                  showCheckmark: false,
                  selected: _colour == colour,
                  onSelected: (_) => setState(() => _colour = colour),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            inputFormatters: nameLimit,
            controller: _note,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'e.g. long',
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (widget.band != null)
        TextButton(
          onPressed: () => Navigator.pop(context, _band(removed: true)),
          child: const Text('Remove'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _colour == null
            ? null
            : () => Navigator.pop(context, _band()),
        child: Text(widget.band == null ? 'Add' : 'OK'),
      ),
    ],
  );
}
