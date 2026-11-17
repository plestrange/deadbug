import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../providers.dart';
import 'common.dart';

/// Your account's timer settings: what a workout uses wherever its blocks
/// and exercises don't set their own. Each change saves right away.
class TimerSettingsScreen extends ConsumerStatefulWidget {
  const TimerSettingsScreen({super.key});

  @override
  ConsumerState<TimerSettingsScreen> createState() =>
      _TimerSettingsScreenState();
}

class _TimerSettingsScreenState extends ConsumerState<TimerSettingsScreen> {
  /// Changes sent but not yet answered, shown straight away.
  final _pending = <String, int>{};

  static const _settings = [
    (
      'default_lead_in_s',
      'Get ready',
      'Before a timed hold',
      [0, 3, 5, 10, 15],
    ),
    (
      'default_switch_sides_s',
      'Switch sides',
      'Between left and right',
      [0, 2, 3, 5, 10],
    ),
    (
      'default_rest_after_exercise_s',
      'Rest between exercises',
      null,
      [0, 10, 15, 20, 30, 45, 60, 90, 120],
    ),
    (
      'default_rest_between_rounds_s',
      'Rest between rounds',
      'Circuits: instead of the exercise rest, at the end of a round',
      [0, 15, 30, 45, 60, 90, 120, 180],
    ),
    (
      'default_rest_between_sets_s',
      'Rest between sets',
      'Straight sets: between sets of one exercise',
      [0, 30, 45, 60, 90, 120, 150, 180, 240, 300],
    ),
    (
      'default_rest_after_block_s',
      'Rest between blocks',
      null,
      [0, 30, 60, 90, 120, 180, 240],
    ),
  ];

  Future<void> _set(String field, int seconds) async {
    setState(() => _pending[field] = seconds);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiClientProvider).patch('/me', {field: seconds});
      // New workouts pick these up from fresh session templates; re-saving the
      // workouts also re-saves the copies kept for starting offline.
      ref
        ..invalidate(meProvider)
        ..invalidate(fetchedWorkoutsProvider);
      try {
        await ref.read(meProvider.future); // keep showing the new value
      } catch (_) {
        // Saved; the screen offers a retry for loading it back.
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0
                ? 'No signal: change timers once you\'re online.'
                : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _pending.remove(field));
    }
  }

  static String _label(int s) => switch (s) {
    0 => 'None',
    < 120 => '$s s',
    _ when s % 60 == 0 => '${s ~/ 60} min',
    _ => '${s ~/ 60} min ${s % 60} s',
  };

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Timer settings')),
      body: AsyncBody(
        value: me,
        onRetry: () => ref.invalidate(meProvider),
        builder: (me) => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'Used wherever a workout doesn\'t set its own times. '
                'Workouts you start from now on use them; one already '
                'started keeps its times.',
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final (field, title, subtitle, choices) in _settings)
              _row(field, title, subtitle, choices, me),
          ],
        ),
      ),
    );
  }

  Widget _row(
    String field,
    String title,
    String? subtitle,
    List<int> choices,
    Map<String, dynamic> me,
  ) {
    // 2:30 between sets until the API has the setting.
    final value = _pending[field] ?? (me[field] as int?) ?? 150;
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: DropdownButton<int>(
        value: value,
        onChanged: _pending.containsKey(field)
            ? null
            : (s) {
                if (s != null && s != value) _set(field, s);
              },
        items: [
          for (final s in {...choices, value}.toList()..sort())
            DropdownMenuItem(value: s, child: Text(_label(s))),
        ],
      ),
    );
  }
}
