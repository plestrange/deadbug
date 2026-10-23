import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/workout.dart';
import '../providers.dart';
import '../screens/common.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
import 'history.dart';

/// Ask which workout was done when, and log it as done as planned. Returns
/// the new session, or null if cancelled.
Future<Session?> logPastWorkout(BuildContext context, {DateTime? now}) =>
    showDialog<Session>(
      context: context,
      builder: (context) => _LogPastDialog(now: now ?? DateTime.now()),
    );

class _LogPastDialog extends ConsumerStatefulWidget {
  const _LogPastDialog({required this.now});

  final DateTime now;

  @override
  ConsumerState<_LogPastDialog> createState() => _LogPastDialogState();
}

class _LogPastDialogState extends ConsumerState<_LogPastDialog> {
  WorkoutSummary? _workout;
  late DateTime _day = DateTime(
    widget.now.year,
    widget.now.month,
    widget.now.day - 1,
  );
  late TimeOfDay _time = TimeOfDay.fromDateTime(widget.now);
  bool _saving = false;
  String? _error;

  DateTime get _startedAt =>
      DateTime(_day.year, _day.month, _day.day, _time.hour, _time.minute);

  Future<void> _pickDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(widget.now.year - 5),
      lastDate: widget.now,
    );
    if (day != null) setState(() => _day = day);
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(context: context, initialTime: _time);
    if (time != null) setState(() => _time = time);
  }

  Future<void> _save() async {
    if (_startedAt.isAfter(widget.now)) {
      setState(() => _error = 'That time hasn\'t happened yet.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final session = await ref
          .read(sessionRepositoryProvider)
          .logAsPlanned(_workout!.id, _startedAt);
      ref.invalidate(historyProvider); // it updates again once uploaded
      if (mounted) Navigator.pop(context, session);
    } on CantStart catch (e) {
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final workouts = ref.watch(workoutsProvider);
    return AlertDialog(
      title: const Text('Log a past workout'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AsyncBody(
              value: workouts,
              onRetry: () => ref.invalidate(fetchedWorkoutsProvider),
              builder: (list) => DropdownMenu<WorkoutSummary>(
                expandedInsets: EdgeInsets.zero,
                label: const Text('Workout'),
                onSelected: (w) => setState(() => _workout = w),
                dropdownMenuEntries: [
                  for (final w in list)
                    DropdownMenuEntry(value: w, label: w.name),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: Text(l10n.formatFullDate(_day)),
              onTap: _saving ? null : _pickDay,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text(l10n.formatTimeOfDay(_time)),
              onTap: _saving ? null : _pickTime,
            ),
            const Text('Every set is logged at its target.'),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _workout == null || _saving ? null : _save,
          child: const Text('Log it'),
        ),
      ],
    );
  }
}
