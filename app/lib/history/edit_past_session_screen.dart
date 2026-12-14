import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../bands/band_widgets.dart';
import '../bands/bands.dart';
import '../bands/resistance_widgets.dart';
import '../editor/draft.dart' show formatLift;
import '../editor/pickers.dart';
import '../models/exercise.dart';
import '../models/resistance.dart';
import '../screens/common.dart';
import '../sessions/flow.dart';
import '../sessions/number_row.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import 'history.dart';
import '../weights/bodyweight.dart';
import '../providers.dart';
import '../models/hold.dart';

/// Fix a finished workout afterwards: when it was, what was logged in each
/// round and side, and which exercises were done. Changes are kept on a copy
/// until Save.
class EditPastSessionScreen extends ConsumerWidget {
  const EditPastSessionScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(editableSessionProvider(id));
    return switch (session) {
      AsyncData(:final value) => _Editor(value),
      _ => Scaffold(
        appBar: AppBar(title: const Text('Edit workout')),
        body: AsyncBody(
          value: session,
          onRetry: () => ref.invalidate(editableSessionProvider(id)),
          builder: (_) => const SizedBox(),
        ),
      ),
    };
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor(this.original);

  final Session original;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  /// A copy, so leaving without saving changes nothing, and a refresh of
  /// the original can't undo what's been changed here.
  late final Session _session = Session.fromJson(widget.original.toJson());
  bool _changed = false;
  bool _saving = false;

  void _change(void Function() change) => setState(() {
    change();
    _changed = true;
  });

  /// Go back, once the page knows there's nothing unsaved (so leaving isn't
  /// stopped to ask).
  void _leave() {
    setState(() => _changed = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/history/${_session.id}');
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    _session.renumber();
    // Builds on the copy shown: the server's, unless this phone's own was.
    await ref
        .read(sessionRepositoryProvider)
        .save(_session, basedOn: widget.original.serverRevision);
    // History and the workout update again once it's uploaded.
    ref.invalidate(pastSessionProvider(_session.id));
    ref.invalidate(historyProvider);
    _leave();
  }

  Future<void> _pickWhen() async {
    final started = _session.startedAt.toLocal();
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: started,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(started),
    );
    if (time == null) return;
    final when = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (when.isAfter(now)) {
      _say('That time hasn\'t happened yet.');
      return;
    }
    _change(() => _session.moveTo(when));
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _editSet(
    SessionExercise e,
    int round,
    String? side,
    SetLog? log,
  ) async {
    final values = log == null
        ? _session.prefill(WorkoutStep(_blockOf(e), e, round))
        : Values(
            reps: log.reps,
            durationS: log.durationS,
            weight: log.weight,
            weightUnit: log.weightUnit ?? _session.defaultWeightUnit,
            bandId: log.bandId,
            resistance: log.resistance ?? e.resistance,
          );
    if (values.resistance == null && e.tracksBand && values.bandId == null) {
      values.bandId = ref.read(knownBandsProvider).lightest(e.bandKindId)?.id;
    }
    final result = await showDialog<_SetResult>(
      context: context,
      builder: (context) => _SetDialog(
        title:
            '${e.exerciseName} · Round $round'
            '${side == null ? '' : ' · ${side == 'left' ? 'Left' : 'Right'}'}',
        exercise: e,
        values: values,
        canClear: log != null,
      ),
    );
    switch (result) {
      case _SetResult.save:
        _change(() => _session.setLog(e, round, side, values));
      case _SetResult.clear:
        _change(() => _session.clearLog(e, log!));
      case null:
        break;
    }
  }

  SessionBlock _blockOf(SessionExercise e) =>
      _session.blocks.firstWhere((b) => b.exercises.contains(e));

  Future<Exercise?> _pick({String? insteadOf}) =>
      pickExercise(context, insteadOf: insteadOf);

  Future<void> _swap(SessionExercise e) async {
    final picked = await _pick(insteadOf: e.exerciseId);
    if (picked == null) return;
    _change(
      () => _session.swap(
        e,
        exerciseId: picked.id,
        exerciseName: picked.name,
        tracksReps: picked.tracksReps,
        tracksDuration: picked.tracksDuration,
        tracksWeight: picked.tracksWeight,
        sides: picked.defaultSides,
        bandKindId: picked.bandKindId,
        resistance: picked.defaultResistance,
        resistances: picked.resistances,
        lasts: picked.lasts,
      ),
    );
  }

  Future<void> _add(SessionBlock block) async {
    final picked = await _pick();
    if (picked == null) return;
    _change(
      () => _session.addExercise(
        block,
        exerciseId: picked.id,
        exerciseName: picked.name,
        tracksReps: picked.tracksReps,
        tracksDuration: picked.tracksDuration,
        tracksWeight: picked.tracksWeight,
        sides: picked.defaultSides,
        bandKindId: picked.bandKindId,
        resistance: picked.defaultResistance,
        resistances: picked.resistances,
        lasts: picked.lasts,
      ),
    );
  }

  Future<bool> _confirmRemove(SessionExercise e) async =>
      e.sets.isEmpty ||
      await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text('Remove ${e.exerciseName}?'),
              content: Text(
                'Its ${e.sets.length} logged '
                '${e.sets.length == 1 ? 'set goes' : 'sets go'} too.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Keep'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Remove'),
                ),
              ],
            ),
          ) ==
          true;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final started = _session.startedAt.toLocal();
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Discard your changes?'),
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
        );
        if (discard == true) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Edit ${_session.name}'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: _changed && !_saving ? _save : null,
                child: const Text('Save'),
              ),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                ListTile(
                  leading: const Icon(Icons.event),
                  title: Text(
                    '${l10n.formatFullDate(started)} · '
                    '${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(started))}',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _pickWhen,
                ),
                for (final block in _session.blocks) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      '${block.name} · ${block.rounds} '
                      '${block.flow == 'circuit' ? 'rounds' : 'sets each'}',
                      style: text.titleSmall,
                    ),
                  ),
                  for (final (i, e) in block.exercises.indexed)
                    if (e.status != 'swapped_out')
                      _ExerciseCard(
                        session: _session,
                        exercise: e,
                        replaces: block.exercises
                            .where((o) => o.id == e.replacesSessionExerciseId)
                            .firstOrNull
                            ?.exerciseName,
                        first: i == 0,
                        last: i == block.exercises.length - 1,
                        onSet: (round, side, log) =>
                            _editSet(e, round, side, log),
                        onAddSet: () => _change(() => _session.addSet(e)),
                        onSkip: () => _change(() => _session.skip(e)),
                        onUnskip: () => _change(() => _session.unskip(e)),
                        onSwap: () => _swap(e),
                        onMove: (delta) =>
                            _change(() => _session.move(e, delta)),
                        onRemove: () async {
                          if (await _confirmRemove(e)) {
                            _change(() => _session.remove(e));
                          }
                        },
                      ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () => _add(block),
                        icon: const Icon(Icons.add),
                        label: const Text('Add exercise'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExerciseCard extends ConsumerWidget {
  const _ExerciseCard({
    required this.session,
    required this.exercise,
    required this.replaces,
    required this.first,
    required this.last,
    required this.onSet,
    required this.onAddSet,
    required this.onSkip,
    required this.onUnskip,
    required this.onSwap,
    required this.onMove,
    required this.onRemove,
  });

  final Session session;
  final SessionExercise exercise;

  /// The exercise this one was done instead of, if any.
  final String? replaces;
  final bool first;
  final bool last;
  final void Function(int round, String? side, SetLog? log) onSet;
  final VoidCallback onAddSet;
  final VoidCallback onSkip;
  final VoidCallback onUnskip;
  final VoidCallback onSwap;
  final ValueChanged<int> onMove;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(knownBandsProvider);
    final e = exercise;
    final skipped = e.status == 'skipped';
    final scheme = Theme.of(context).colorScheme;
    return Card.outlined(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(
                e.exerciseName,
                style: skipped
                    ? const TextStyle(decoration: TextDecoration.lineThrough)
                    : null,
              ),
              subtitle: replaces == null && !skipped
                  ? null
                  : Text(
                      [
                        if (replaces != null) 'In place of $replaces',
                        if (skipped) 'Skipped',
                      ].join(' · '),
                    ),
              trailing: PopupMenuButton<String>(
                tooltip: 'Change ${e.exerciseName}',
                onSelected: (choice) => switch (choice) {
                  'skip' => onSkip(),
                  'unskip' => onUnskip(),
                  'swap' => onSwap(),
                  'up' => onMove(-1),
                  'down' => onMove(1),
                  _ => onRemove(),
                },
                itemBuilder: (context) => [
                  if (skipped)
                    const PopupMenuItem(value: 'unskip', child: Text('Un-skip'))
                  else
                    const PopupMenuItem(value: 'skip', child: Text('Skipped')),
                  const PopupMenuItem(
                    value: 'swap',
                    child: Text('Swap for another'),
                  ),
                  PopupMenuItem(
                    value: 'up',
                    enabled: !first,
                    child: const Text('Move up'),
                  ),
                  PopupMenuItem(
                    value: 'down',
                    enabled: !last,
                    child: const Text('Move down'),
                  ),
                  const PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
            ),
            for (final (round, side, log) in session.rowsOf(e))
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: Icon(
                  log == null
                      ? Icons.radio_button_unchecked
                      : Icons.check_circle,
                  color: log == null ? scheme.outline : scheme.primary,
                ),
                title: Text(
                  'Round $round'
                  '${side == null ? '' : ' · ${side == 'left' ? 'Left' : 'Right'}'}',
                ),
                trailing: Text(
                  log == null
                      ? 'Not done'
                      : describeSet(log, withSide: false, bands: bands),
                ),
                onTap: () => onSet(round, side, log),
              ),
            if (!skipped)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: OutlinedButton.icon(
                  onPressed: onAddSet,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add a set'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _SetResult { save, clear }

/// The numbers for one round and side, with the same − and + as during a
/// workout.
class _SetDialog extends ConsumerStatefulWidget {
  const _SetDialog({
    required this.title,
    required this.exercise,
    required this.values,
    required this.canClear,
  });

  final String title;
  final SessionExercise exercise;

  /// Changed in place.
  final Values values;
  final bool canClear;

  @override
  ConsumerState<_SetDialog> createState() => _SetDialogState();
}

class _SetDialogState extends ConsumerState<_SetDialog> {
  late String? _bandKindId =
      widget.exercise.bandKindId ??
      ref.read(knownBandsProvider).kindOf(widget.values.bandId)?.id;

  Future<void> _switchTo(String resistance) async {
    final v = widget.values;
    if (resistance == 'band') {
      final bands = ref.read(knownBandsProvider);
      final kind = await bandKindFor(
        context,
        bands,
        kindId: _bandKindId,
        lastBandId: widget.exercise.lasts['band']?.bandId,
      );
      if (kind == null || !mounted) return;
      _bandKindId = kind;
      v.bandId ??= bands.lightest(kind)?.id;
    }
    setState(() {
      // A dumbbell's weight isn't the kettlebell's.
      if (resistance != v.resistance) v.weight = null;
      v.resistance = resistance;
    });
  }

  void _save() {
    final v = widget.values;
    if (v.resistance != null) {
      if (!isWeighted(v.resistance)) v.weight = null;
      if (v.resistance == loadedBodyweight) v.weight ??= 0;
      if (v.resistance != 'band') v.bandId = null;
    }
    if (v.weight != null) {
      v.weightUnit ??= ref.read(weightUnitProvider).value ?? 'lb';
    }
    Navigator.pop(context, _SetResult.save);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    final v = widget.values;
    final choice = v.resistance != null;
    final weight = choice ? isWeighted(v.resistance) : e.tracksWeight;
    final band = choice ? v.resistance == 'band' : e.tracksBand;
    final loaded = v.resistance == loadedBodyweight;
    final measured =
        e.tracksReps || e.tracksDuration || weight || band || choice;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!measured) const Text('Nothing to measure: it\'s done or not.'),
            if (choice && e.resistances.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ResistanceChips(
                  offered: e.resistances,
                  selected: v.resistance,
                  onSelected: _switchTo,
                ),
              ),
            if (e.tracksReps)
              NumberRow(
                label: 'Reps',
                value: v.reps?.toDouble(),
                step: 1,
                format: (n) => '${n.toInt()}',
                onChanged: (n) => setState(() => v.reps = n?.toInt()),
              ),
            if (e.tracksDuration)
              NumberRow(
                label: holdField(withReps: e.tracksReps),
                value: v.durationS?.toDouble(),
                step: 5,
                format: (n) => '${n.toInt()}',
                onChanged: (n) => setState(() => v.durationS = n?.toInt()),
              ),
            if (weight) ...[
              NumberRow(
                label: 'Weight',
                value: v.weight ?? (loaded ? 0 : null),
                lowest: loaded ? null : 0,
                onType: loaded
                    ? () => typeBodyweight(
                        context,
                        value: v.weight ?? 0,
                        onChanged: (n) => setState(() => v.weight = n),
                      )
                    : null,
                step: v.weightUnit == 'kg' ? 2.5 : 5,
                decimals: true,
                format: (n) => formatLift(v.resistance, n, '').trim(),
                onChanged: (n) => setState(() => v.weight = n),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final unit in ['lb', 'kg'])
                    ChoiceChip(
                      label: Text(unit),
                      selected: v.weightUnit == unit,
                      onSelected: (_) => setState(() => v.weightUnit = unit),
                    ),
                ],
              ),
            ],
            if (band && _bandKindId == null)
              OutlinedButton(
                onPressed: () => _switchTo('band'),
                child: const Text('Choose your bands'),
              ),
            if (band && _bandKindId != null)
              BandCard(
                bands: ref.watch(knownBandsProvider),
                kindId: _bandKindId!,
                bandId: v.bandId,
                onChanged: (id) => setState(() => v.bandId = id),
              ),
          ],
        ),
      ),
      actions: [
        if (widget.canClear)
          TextButton(
            onPressed: () => Navigator.pop(context, _SetResult.clear),
            child: const Text('Not done'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
