import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../bands/band_widgets.dart';
import '../bands/bands.dart';
import '../bands/resistance_widgets.dart';
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../providers.dart';
import 'common.dart';
import '../text_limits.dart';

/// Edit one of your own exercises. Its defaults (metrics, sides) pre-fill it
/// when it's added to a plan; plans that already use it keep their own
/// settings.
class ExerciseEditScreen extends ConsumerWidget {
  const ExerciseEditScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercise = ref.watch(exerciseProvider(id));
    return Scaffold(
      appBar: AppBar(title: const Text('Edit exercise')),
      body: AsyncBody(
        value: exercise,
        onRetry: () => ref.invalidate(exerciseProvider(id)),
        builder: (ex) => ex.custom
            ? _ExerciseForm(exercise: ex)
            : const Center(child: Text('Built-in exercises can\'t be edited.')),
      ),
    );
  }
}

class _ExerciseForm extends ConsumerStatefulWidget {
  const _ExerciseForm({required this.exercise});

  final Exercise exercise;

  @override
  ConsumerState<_ExerciseForm> createState() => _ExerciseFormState();
}

class _ExerciseFormState extends ConsumerState<_ExerciseForm> {
  late final _name = TextEditingController(text: widget.exercise.name);
  late final _equipment = TextEditingController(
    text: widget.exercise.equipment,
  );
  late final _instructions = TextEditingController(
    text: widget.exercise.instructions,
  );
  late String _sides = widget.exercise.defaultSides;
  late bool _reps = widget.exercise.tracksReps;
  late bool _duration = widget.exercise.tracksDuration;
  late bool _weight = widget.exercise.tracksWeight;
  late bool _distance = widget.exercise.tracksDistance;
  late String? _bandKindId = widget.exercise.bandKindId;
  late bool _bandAssists = widget.exercise.bandAssists;
  late final Set<String> _muscles = {...widget.exercise.muscles};
  late final Set<String> _resistances = {...widget.exercise.resistances};
  late String? _usual = widget.exercise.defaultResistance;
  bool _saving = false;

  /// What it can be done with, in the order offered.
  List<String> get _offered => [
    for (final r in allResistances)
      if (_resistances.contains(r)) r,
  ];

  /// Add or take away something it can be done with. A band asks which set.
  Future<void> _offer(String resistance, bool on) async {
    if (resistance == 'band' && on && _bandKindId == null) {
      final kind = await pickBandKind(context);
      if (kind == null || !mounted) return;
      _bandKindId = kind;
    }
    setState(() {
      on ? _resistances.add(resistance) : _resistances.remove(resistance);
      // Bodyweight ± covers these two.
      const covered = {'bodyweight', 'weight'};
      if (on && resistance == loadedBodyweight) {
        _resistances.removeAll(covered);
      } else if (on && covered.contains(resistance)) {
        _resistances.remove(loadedBodyweight);
      }
      if (!_resistances.contains('band') &&
          (resistance == 'band' || _resistances.isNotEmpty)) {
        _bandKindId = null;
      }
      if (!_resistances.contains(_usual)) _usual = _offered.firstOrNull;
      if (_resistances.isNotEmpty) _weight = isWeighted(_usual);
    });
  }

  /// The library's muscle names, head to toe, so the Exercises filters
  /// match. Anything else already on the exercise is kept and offered too.
  static const _libraryMuscles = [
    'neck',
    'traps',
    'shoulders',
    'chest',
    'biceps',
    'triceps',
    'forearms',
    'lats',
    'middle back',
    'lower back',
    'abdominals',
    'glutes',
    'abductors',
    'adductors',
    'quadriceps',
    'hamstrings',
    'calves',
  ];

  late final List<String> _muscleChoices = [
    ..._libraryMuscles,
    for (final m in widget.exercise.muscles)
      if (!_libraryMuscles.contains(m)) m,
  ];

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String? _blankToNull(String text) =>
      text.trim().isEmpty ? null : text.trim();

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      _snack('Give the exercise a name');
      return;
    }
    setState(() => _saving = true);
    final id = widget.exercise.id;
    try {
      await ref.read(apiClientProvider).patch('/exercises/$id', {
        'name': _name.text.trim(),
        'default_sides': _sides,
        'tracks_reps': _reps,
        'tracks_duration': _duration,
        'tracks_weight': _weight,
        'tracks_distance': _distance,
        'band_kind_id': _bandKindId,
        'resistances': _offered,
        'default_resistance': _usual,
        'band_assists': _bandKindId != null && _bandAssists,
        'equipment': _blankToNull(_equipment.text),
        'instructions': _blankToNull(_instructions.text),
        // In the order offered, so the exercise page lists them the same way.
        'muscles': [
          for (final m in _muscleChoices)
            if (_muscles.contains(m)) m,
        ],
      });
      ref.invalidate(exerciseProvider(id));
      ref.invalidate(fetchedExercisesProvider);
      ref.invalidate(exercisesProvider);
      if (mounted) context.pop();
    } on ApiException catch (e) {
      setState(() => _saving = false);
      _snack(e.message); // e.g. "You already have Bird dog"
    }
  }

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Widget _metric(String label, bool value, ValueChanged<bool> onChanged) =>
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: (v) => setState(() => onChanged(v!)),
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final form = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          inputFormatters: nameLimit,
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        const SizedBox(height: 24),
        Text('Sides', style: text.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in ['both_together', 'each_side', 'alternating'])
              ChoiceChip(
                label: Text(sidesLabel(s)),
                selected: _sides == s,
                onSelected: (_) => setState(() => _sides = s),
              ),
          ],
        ),
        const SizedBox(height: 24),
        Text('Tracks', style: text.titleMedium),
        _metric('Reps', _reps, (v) => _reps = v),
        _metric('Time', _duration, (v) => _duration = v),
        if (_resistances.isEmpty)
          _metric('Weight', _weight, (v) {
            _weight = v;
            if (v) _bandKindId = null; // a band or a weight
          }),
        if (_resistances.isEmpty)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Band'),
            subtitle: const Text('Log which colour band you used'),
            value: _bandKindId != null,
            onChanged: (on) async {
              if (on!) {
                final kind = await pickBandKind(context);
                if (kind == null) return;
                setState(() {
                  _bandKindId = kind;
                  _weight = false;
                });
              } else {
                setState(() => _bandKindId = null);
              }
            },
          ),
        if (_bandKindId != null)
          _BandSettings(
            kindId: _bandKindId!,
            assists: _bandAssists,
            onKind: (k) => setState(() => _bandKindId = k),
            onAssists: (a) => setState(() => _bandAssists = a),
          ),
        _metric('Distance', _distance, (v) => _distance = v),
        const SizedBox(height: 24),
        Text('Can be done with', style: text.titleMedium),
        Text(
          'Pick more than one to switch between them during a workout. Each '
          'remembers its own weight. Bodyweight ± is for lifts like pull-ups, '
          'where you add weight or get help.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final r in allResistances)
              FilterChip(
                label: Text(resistanceLabel(r)),
                selected: _resistances.contains(r),
                onSelected: (on) => _offer(r, on),
              ),
          ],
        ),
        if (_resistances.length > 1) ...[
          const SizedBox(height: 16),
          Text('Usually', style: text.titleSmall),
          const SizedBox(height: 4),
          ResistanceChips(
            offered: _offered,
            selected: _usual,
            onSelected: (r) => setState(() {
              _usual = r;
              _weight = isWeighted(r);
            }),
          ),
        ],
        const SizedBox(height: 24),
        Text('Muscles', style: text.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in _muscleChoices)
              FilterChip(
                label: Text(_capitalize(m)),
                selected: _muscles.contains(m),
                onSelected: (on) =>
                    setState(() => on ? _muscles.add(m) : _muscles.remove(m)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          inputFormatters: nameLimit,
          controller: _equipment,
          decoration: const InputDecoration(
            labelText: 'Equipment',
            hintText: 'e.g. band, dumbbell',
          ),
        ),
        TextField(
          inputFormatters: textLimit,
          controller: _instructions,
          decoration: const InputDecoration(
            labelText: 'Instructions',
            hintText: 'One step per line',
          ),
          maxLines: null,
          minLines: 3,
        ),
        const SizedBox(height: 16),
        Text(
          'These are the defaults when you add this exercise to a plan. '
          'Plans that already use it keep their own settings; change '
          'those in the workout editor.',
          style: text.bodySmall,
        ),
      ],
    );
    // Save stays pinned at the bottom, so it's visible without scrolling.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          children: [
            Expanded(child: form),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Which set of bands, and whether a heavier band makes it harder.
class _BandSettings extends ConsumerWidget {
  const _BandSettings({
    required this.kindId,
    required this.assists,
    required this.onKind,
    required this.onAssists,
  });

  final String kindId;
  final bool assists;
  final ValueChanged<String> onKind;
  final ValueChanged<bool> onAssists;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = ref.watch(knownBandsProvider).kind(kindId);
    return Padding(
      padding: const EdgeInsets.only(left: 16, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Set of bands'),
            subtitle: Text(kind?.name ?? '…'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final picked = await pickBandKind(context, current: kindId);
              if (picked != null) onKind(picked);
            },
          ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Adds resistance')),
              ButtonSegment(value: true, label: Text('Assists')),
            ],
            selected: {assists},
            showSelectedIcon: false,
            onSelectionChanged: (v) => onAssists(v.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              assists
                  ? 'The band helps, as in assisted pull-ups: a lighter band '
                        'is progress.'
                  : 'A heavier band is harder: moving up is progress.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
