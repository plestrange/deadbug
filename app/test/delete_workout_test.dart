import 'package:deadbug/models/workout.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/screens/workout_screen.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Session unfinished(String name, String? workoutId) => Session(
  id: '$name $workoutId',
  name: name,
  status: 'paused',
  startedAt: DateTime.utc(2026, 12, 15),
  blocks: [],
  workoutId: workoutId,
);

void main() {
  test('a session of the workout counts, by version or name', () {
    final sessions = [
      unfinished('PT routine', 'v2'), // this version
      unfinished('PT routine', 'v1'), // an earlier version, same name
      unfinished('Legs day', 'v9'), // another workout
      unfinished('Logged by hand', null),
    ];
    expect(unfinishedCount(sessions, 'v2', 'PT routine'), 2);
    // Another workout has the name too: only this version counts.
    expect(unfinishedCount(sessions, 'v2', null), 1);
    expect(unfinishedCount(sessions, 'v3', 'Upper body'), 0);
  });

  /// Opens "Delete PT routine?" for version v2, with [sessions] unfinished
  /// here and [others] the names of the other workouts.
  Future<void> openDelete(
    WidgetTester tester,
    Future<List<Session>> Function() sessions, {
    List<String> others = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unfinishedSessionsProvider.overrideWith((ref) => sessions()),
          fetchedWorkoutsProvider.overrideWith(
            (ref) async => [
              for (final (i, n) in others.indexed) {'id': 'w$i', 'name': n},
            ],
          ),
          archivedWorkoutsProvider.overrideWith(
            (ref) async => <WorkoutSummary>[],
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              // Loaded, as on the Workouts tab.
              ref.watch(fetchedWorkoutsProvider);
              ref.watch(archivedWorkoutsProvider);
              return TextButton(
                onPressed: () =>
                    changeWorkout(context, ref, 'v2', 'PT routine', 'delete'),
                child: const Text('Delete'),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete PT routine?'), findsOneWidget);
  }

  Finder saying(String text) => find.textContaining(text, findRichText: true);

  testWidgets('no unfinished session: no note', (tester) async {
    await openDelete(tester, () async => []);
    expect(saying('unfinished'), findsNothing);
    expect(saying('Your history keeps'), findsOneWidget);
  });

  testWidgets('one unfinished session: said, and that it stays', (
    tester,
  ) async {
    await openDelete(tester, () async => [unfinished('PT routine', 'v2')]);
    expect(saying('You have an unfinished session of it. It stays'), findsOne);
  });

  testWidgets('several: how many', (tester) async {
    await openDelete(
      tester,
      () async => [
        unfinished('PT routine', 'v2'),
        unfinished('PT routine', 'v1'),
      ],
    );
    expect(saying('You have 2 unfinished sessions of it. They stay'), findsOne);
  });

  testWidgets('another workout with the name: matched by version only', (
    tester,
  ) async {
    await openDelete(
      tester,
      () async => [unfinished('PT routine', 'v1')],
      others: ['PT routine'],
    );
    expect(saying('unfinished'), findsNothing);
  });

  testWidgets('can\'t read the sessions: the dialog opens anyway', (
    tester,
  ) async {
    await openDelete(tester, () async => throw StateError('bad session'));
    expect(saying('unfinished'), findsNothing);
    expect(find.text('Cancel'), findsOneWidget);
  });
}
