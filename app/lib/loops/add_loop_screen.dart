import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../providers.dart';
import '../text_limits.dart';
import 'gpx.dart';
import 'loop.dart';
import 'loop_fields.dart';
import 'loop_map.dart';

/// Add a loop: choose its file, check the name, distance and map, and save.
class AddLoopScreen extends ConsumerStatefulWidget {
  const AddLoopScreen({super.key});

  @override
  ConsumerState<AddLoopScreen> createState() => _AddLoopScreenState();
}

class _AddLoopScreenState extends ConsumerState<AddLoopScreen> {
  /// The loop's id: the same each time Save is tried, so a save that got there unheard
  /// isn't added twice. Another file is another loop.
  String _id = const Uuid().v4();

  GpxRoute? _route;
  DistanceField? _distance;
  final _name = TextEditingController();

  /// The name the last file gave, to replace only that with the next one's.
  String _fileName = '';

  String? _fileProblem;
  String? _nameProblem;
  bool _reading = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _distance?.controller.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    if (_reading || _saving) return;
    final unit = ref.read(distanceUnitProvider).value ?? 'km';
    setState(() => _reading = true);
    GpxRoute? route;
    String? problem;
    try {
      final bytes = await ref.read(pickGpxProvider)();
      if (bytes == null) {
        if (mounted) setState(() => _reading = false);
        return;
      }
      route = await loadGpx(bytes);
    } on GpxException catch (e) {
      problem = e.message;
    } catch (_) {
      // Not logged: the error could name the file or hold some of it.
      problem = "Couldn't open this file.";
    }
    if (!mounted) return;
    final old = _distance;
    setState(() {
      _reading = false;
      _fileProblem = problem;
      _route = route;
      _distance = route == null ? null : DistanceField(route.distanceM, unit);
      if (route == null) return;
      _id = const Uuid().v4();
      _nameProblem = null;
      final name = fitText(route.name ?? '', nameMax);
      if (_name.text.trim().isEmpty || _name.text == _fileName) {
        _name.text = _fileName = name;
      }
    });
    // Once the field that used it is gone.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => old.controller.dispose(),
      );
    }
  }

  /// What Save would send, or null when something's missing.
  Loop? get _loop {
    final name = _name.text.trim();
    final route = _route;
    final meters = _distance?.meters;
    if (name.isEmpty || route == null || meters == null) return null;
    return Loop(id: _id, name: name, distanceM: meters, points: route.points);
  }

  Future<void> _save() async {
    final loop = _loop;
    if (loop == null || _saving) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      await ref.read(loopChangesProvider).add(loop);
      if (mounted) context.go('/plan/loops/${loop.id}');
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (e.statusCode == 409) _nameProblem = e.message;
      });
      if (e.statusCode != 409) {
        messenger.showSnackBar(SnackBar(content: Text(loopProblem(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    ref.watch(distanceUnitProvider); // ready by the time a file is chosen
    final route = _route;
    final distance = _distance;
    return Scaffold(
      appBar: AppBar(title: const Text('Add a loop')),
      body: ListView(
        // Nothing to scroll leaves drags to the map.
        physics: const ScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (route == null) ...[
            Text(
              'MapMyRun and Garmin Connect can both export a route as a GPX '
              'file. Only the route and its name are used: times and heart '
              'rate stay on this device.',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 16),
          ] else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 260,
                child: LoopMap(points: route.points),
              ),
            ),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: _reading || _saving ? null : _choose,
            icon: const Icon(Icons.folder_open),
            label: Text(
              _reading
                  ? 'Opening…'
                  : route == null
                  ? 'Choose a GPX file'
                  : 'Choose another file',
            ),
          ),
          if (_fileProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                problem,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          if (distance != null) ...[
            const SizedBox(height: 20),
            LoopNameInput(
              controller: _name,
              error: _nameProblem,
              onChanged: (_) => setState(() => _nameProblem = null),
            ),
            const SizedBox(height: 16),
            LoopDistanceInput(
              key: ObjectKey(distance),
              field: distance,
              helper: 'Worked out from the file. Correct it if it looks off.',
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _loop == null || _saving || _reading ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
