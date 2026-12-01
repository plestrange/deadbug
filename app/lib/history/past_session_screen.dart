import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../bands/bands.dart';
import '../progress/progress.dart';
import '../providers.dart';
import '../screens/common.dart';
import '../sessions/flow.dart';
import '../sessions/session.dart';
import '../sessions/session_repository.dart';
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
          if (session.value case final s?)
            _SessionMenu(s, onDeleted: () => context.go('/history')),
        ],
      ),
      body: AsyncBody(
        value: session,
        onRetry: () => ref.invalidate(pastSessionProvider(id)),
        builder: (s) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [PastSessionDetails(s)],
            ),
          ),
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
  Widget build(BuildContext context, WidgetRef ref) => Card(
    margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    child: Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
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
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => context.push('/history/$id/edit'),
                  ),
                  // Once it's deleted, History drops this card.
                  _SessionMenu(s),
                ],
              ),
            ),
            // The date is in the day heading; inside a card, blocks are
            // sections rather than cards of their own.
            PastSessionDetails(s, showDate: false, inCard: true),
          ],
        ),
      ),
    ),
  );
}

/// More for a past session: for now, Delete.
class _SessionMenu extends ConsumerWidget {
  const _SessionMenu(this.session, {this.onDeleted});

  final Session session;
  final VoidCallback? onDeleted;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${session.name}?'),
        content: const Text(
          'Its sets come out of your history and progress. This can\'t be '
          'undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // Kept, since the screen may be gone by the time the request finishes.
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(sessionRepositoryProvider).delete(session.id);
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0
                ? 'No signal: delete it once you\'re online.'
                : e.message,
          ),
        ),
      );
      return;
    }
    // Leave first: reloading the deleted session would only show an error.
    onDeleted?.call();
    container
      ..invalidate(historyProvider)
      ..invalidate(progressProvider)
      ..invalidate(exerciseProgressProvider);
    messenger.showSnackBar(SnackBar(content: Text('Deleted ${session.name}')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopupMenuButton<String>(
    tooltip: 'More',
    onSelected: (_) => _delete(context, ref),
    itemBuilder: (context) => const [
      PopupMenuItem(value: 'delete', child: Text('Delete')),
    ],
  );
}

class PastSessionDetails extends ConsumerWidget {
  const PastSessionDetails(
    this.session, {
    super.key,
    this.showDate = true,
    this.inCard = false,
  });

  final Session session;
  final bool showDate;

  /// Already inside a card: no summary card, and blocks as plain sections.
  final bool inCard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(weightUnitProvider).value;
    final l10n = MaterialLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final muted = text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final started = session.startedAt.toLocal();
    final minutes = session.endedAt?.difference(session.startedAt).inMinutes;
    final names = {
      for (final b in session.blocks)
        for (final e in b.exercises) e.id: e.exerciseName,
    };
    final exercises = [
      for (final b in session.blocks)
        for (final e in b.exercises)
          if (e.status != 'swapped_out') e,
    ];
    // The same measure as the ring in the History list.
    final percentDone =
        (SessionSummary.fromSession(
                  session,
                  pendingUpload: false,
                ).fractionDone *
                100)
            .floor();
    final when = [
      if (showDate) l10n.formatFullDate(started),
      l10n.formatTimeOfDay(TimeOfDay.fromDateTime(started)),
    ].join(' · ');

    Widget stat(String value, String label) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: text.headlineSmall),
          Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );

    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(when, style: inCard ? muted : text.titleSmall),
        const SizedBox(height: 10),
        Row(
          children: [
            // How long only matters for cardio (running, biking).
            if (exercises.any((e) => e.tracksDistance))
              stat(
                minutes != null && minutes > 0 ? '$minutes min' : '–',
                'Time',
              ),
            stat('$percentDone%', 'Done'),
            stat('${session.setsLogged}', 'Sets'),
          ],
        ),
      ],
    );

    Widget block(SessionBlock block) {
      final rows = [
        for (final e in block.exercises)
          Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(
                  switch (e.status) {
                    'done' => Icons.check_circle,
                    'skipped' || 'swapped_out' => Icons.remove_circle_outline,
                    _ => Icons.radio_button_unchecked,
                  },
                  size: 22,
                  color: e.status == 'done'
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.exerciseName,
                        style: text.titleSmall?.copyWith(
                          decoration: isActive(e)
                              ? null
                              : TextDecoration.lineThrough,
                        ),
                      ),
                      Text(
                        [
                          if (names[e.replacesSessionExerciseId]
                              case final name?)
                            'In place of $name',
                          describeSets(
                            e,
                            unit: unit,
                            bands: ref.watch(knownBandsProvider),
                          ),
                        ].join(' · '),
                        style: muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ];
      final header = Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Text(
          '${block.name} · ${block.rounds} '
          '${block.flow == 'circuit' ? 'rounds' : 'sets each'}',
          style: text.titleSmall?.copyWith(
            color: inCard ? scheme.onSurfaceVariant : null,
          ),
        ),
      );
      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, ...rows],
      );
      return inCard
          ? content
          : Card(
              margin: const EdgeInsets.only(top: 12),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: content,
              ),
            );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inCard)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: summary,
          )
        else
          Card(
            margin: EdgeInsets.zero,
            child: Padding(padding: const EdgeInsets.all(16), child: summary),
          ),
        if (session.notes case final notes?)
          Padding(
            padding: inCard
                ? const EdgeInsets.fromLTRB(16, 8, 16, 0)
                : const EdgeInsets.only(top: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.sticky_note_2_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(notes, style: text.bodyLarge)),
              ],
            ),
          ),
        for (final b in session.blocks) block(b),
      ],
    );
  }
}
