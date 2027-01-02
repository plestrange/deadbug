import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../activities/activity.dart' show formatDistance;
import '../api/api_client.dart';
import '../providers.dart';
import '../screens/common.dart';
import 'loop.dart';
import 'loop_fields.dart';
import 'loop_map.dart';

/// One loop: its map and distance, and a menu to change or remove it.
class LoopScreen extends ConsumerWidget {
  const LoopScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loops = ref.watch(loopsProvider);
    final loop = loops.value?.where((l) => l.id == id).firstOrNull;
    if (loop != null) return _Loop(loop);
    // The saved copy may lack one added on another device: wait for the API.
    final waiting = ref.watch(fetchedLoopsProvider).isLoading;
    return Scaffold(
      appBar: AppBar(title: const Text('Loop')),
      body: AsyncBody(
        value: waiting ? const AsyncLoading<List<Loop>>() : loops,
        onRetry: () => ref.invalidate(fetchedLoopsProvider),
        builder: (_) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("This loop isn't here any more."),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => context.go('/plan/loops'),
                child: const Text('See your loops'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Loop extends ConsumerWidget {
  const _Loop(this.loop);

  final Loop loop;

  void _rename(BuildContext context, WidgetRef ref) {
    showDialog<void>(
      context: context,
      builder: (context) => _RenameDialog(loop),
    );
  }

  void _correctDistance(BuildContext context, String unit) {
    showDialog<void>(
      context: context,
      builder: (context) => _DistanceDialog(loop, unit: unit),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${loop.name}?'),
        content: const Text(
          'It leaves your loops. To have it back, add its file again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    try {
      await ref.read(loopChangesProvider).remove(loop.id);
      if (context.mounted) router.go('/plan/loops');
      messenger.showSnackBar(SnackBar(content: Text('Removed ${loop.name}')));
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(loopProblem(e, what: 'removed'))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    return Scaffold(
      appBar: AppBar(
        title: Text(loop.name),
        actions: [
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            onSelected: (choice) => choice(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => _rename(context, ref),
                child: const Text('Rename'),
              ),
              PopupMenuItem(
                value: () => _correctDistance(context, unit),
                child: const Text('Correct distance'),
              ),
              PopupMenuItem(
                value: () => _remove(context, ref),
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => ListView(
          // Nothing to scroll leaves drags to the map.
          physics: const ScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                // Room below for a thumb to scroll by on a short screen.
                height: min(
                  constraints.maxWidth * 0.8,
                  constraints.maxHeight * 0.65,
                ),
                child: LoopMap(points: loop.points),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Distance',
                      style: text.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      formatDistance(loop.distanceM, unit),
                      style: text.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A dialog with one field, which stays open to say why it couldn't be saved.
class _EditDialog extends StatelessWidget {
  const _EditDialog({
    required this.title,
    required this.field,
    required this.onSave,
  });

  final String title;
  final Widget field;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: field,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: onSave, child: const Text('Save')),
    ],
  );
}

/// Saving from a dialog: one request at a time, closing once it's saved.
mixin _Saves<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String? problem;
  bool saving = false;

  Future<void> save(Future<void> Function(LoopChanges changes) change) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await change(ref.read(loopChangesProvider));
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        problem = loopProblem(e);
      });
    }
  }
}

class _RenameDialog extends ConsumerStatefulWidget {
  const _RenameDialog(this.loop);

  final Loop loop;

  @override
  ConsumerState<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends ConsumerState<_RenameDialog>
    with _Saves<_RenameDialog> {
  late final _name = TextEditingController(text: widget.loop.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    return _EditDialog(
      title: 'Rename loop',
      field: LoopNameInput(
        controller: _name,
        autofocus: true,
        error: problem,
        onChanged: (_) => setState(() => problem = null),
      ),
      onSave: name.isEmpty || saving
          ? null
          : () => name == widget.loop.name
                ? Navigator.pop(context)
                : save((changes) => changes.rename(widget.loop.id, name)),
    );
  }
}

class _DistanceDialog extends ConsumerStatefulWidget {
  const _DistanceDialog(this.loop, {required this.unit});

  final Loop loop;
  final String unit;

  @override
  ConsumerState<_DistanceDialog> createState() => _DistanceDialogState();
}

class _DistanceDialogState extends ConsumerState<_DistanceDialog>
    with _Saves<_DistanceDialog> {
  late final _field = DistanceField(widget.loop.distanceM, widget.unit);

  @override
  void dispose() {
    _field.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meters = _field.meters;
    return _EditDialog(
      title: 'Correct distance',
      field: LoopDistanceInput(
        field: _field,
        autofocus: true,
        error: problem,
        onChanged: (_) => setState(() => problem = null),
      ),
      onSave: meters == null || saving
          ? null
          : () => !_field.changed
                ? Navigator.pop(context)
                : save(
                    (changes) =>
                        changes.correctDistance(widget.loop.id, meters),
                  ),
    );
  }
}
