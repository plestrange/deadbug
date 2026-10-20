import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../screens/common.dart';
import '../sessions/flow.dart';
import '../sessions/session.dart';
import 'history.dart';

/// A finished workout: what was done, exercise by exercise. Read-only.
class PastSessionScreen extends ConsumerWidget {
  const PastSessionScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(pastSessionProvider(id));
    return Scaffold(
      appBar: AppBar(
        title: Text(session.value?.name ?? 'Workout'),
        actions: [
          if (session.hasValue)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => context.push('/history/$id/edit'),
            ),
        ],
      ),
      body: AsyncBody(
        value: session,
        onRetry: () => ref.invalidate(pastSessionProvider(id)),
        builder: (s) => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [PastSessionDetails(s)],
        ),
      ),
    );
  }
}

/// The same details in a card headed by the workout's name, for showing beside
/// the calendar: one card per workout, so a day's workouts stay apart.
class PastSessionPane extends ConsumerWidget {
  const PastSessionPane({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card.outlined(
    margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    // Brighter than the default outlineVariant, which is faint in dark mode.
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: Theme.of(context).colorScheme.outline),
    ),
    child: Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: AsyncBody(
        value: ref.watch(pastSessionProvider(id)),
        onRetry: () => ref.invalidate(pastSessionProvider(id)),
        builder: (s) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => context.push('/history/$id/edit'),
                  ),
                ],
              ),
            ),
            PastSessionDetails(s, showDate: false), // it's in the day heading
          ],
        ),
      ),
    ),
  );
}

class PastSessionDetails extends StatelessWidget {
  const PastSessionDetails(this.session, {super.key, this.showDate = true});

  final Session session;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final started = session.startedAt.toLocal();
    final minutes = session.endedAt?.difference(session.startedAt).inMinutes;
    final names = {
      for (final b in session.blocks)
        for (final e in b.exercises) e.id: e.exerciseName,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            [
              if (showDate) l10n.formatFullDate(started),
              l10n.formatTimeOfDay(TimeOfDay.fromDateTime(started)),
              if (minutes != null && minutes > 0) '$minutes min',
            ].join(' · '),
            style: text.bodyMedium,
          ),
        ),
        if (session.notes case final notes?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(notes),
          ),
        for (final block in session.blocks) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              '${block.name} · ${block.rounds} '
              '${block.flow == 'circuit' ? 'rounds' : 'sets each'}',
              style: text.titleSmall,
            ),
          ),
          for (final e in block.exercises)
            ListTile(
              dense: true,
              leading: Icon(switch (e.status) {
                'done' => Icons.check_circle,
                'skipped' || 'swapped_out' => Icons.remove_circle_outline,
                _ => Icons.radio_button_unchecked,
              }),
              title: Text(
                e.exerciseName,
                style: isActive(e)
                    ? null
                    : const TextStyle(decoration: TextDecoration.lineThrough),
              ),
              subtitle: Text(
                [
                  if (names[e.replacesSessionExerciseId] case final name?)
                    'In place of $name',
                  describeSets(e),
                ].join(' · '),
              ),
            ),
        ],
      ],
    );
  }
}
