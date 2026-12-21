import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/bands/bands.dart';
import 'package:deadbug/models/exercise.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:deadbug/sessions/session_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'bands_test.dart' as band_fixtures show banded, bands;
import 'flow_test.dart' show block, exercise;

void main() {
  late SessionRepository repo;
  late Session session;

  /// What the API answers; offline when null.
  Future<http.Response> Function(http.Request)? serve;

  /// Set up inside the test, so all the storage futures belong to the test's
  /// fake clock (a future from setUp would never complete under pump()).
  Future<void> open(
    WidgetTester tester, {
    bool rests = false,
    List<Exercise> library = const [],
    List<Map<String, dynamic>>? blocks,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    // Offline: everything stays on the phone, which is what's being tested.
    serve = null;
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient(
        (request) async =>
            serve?.call(request) ?? (throw http.ClientException('offline')),
      ),
    );
    repo = SessionRepository(api, LocalStore(SharedPreferencesAsync()));
    session = Session.start({
      'workout_id': 'w1',
      'name': 'PT routine',
      'default_weight_unit': 'lb',
      'blocks':
          blocks ??
          [
            block('Mobility', 'circuit', 2, [
              exercise('Clamshell', sides: 'each_side', targetReps: 12),
              exercise(
                'Goblet squat',
                weight: true,
                targetReps: 10,
                targetWeight: 35,
                targetWeightUnit: 'lb',
              ),
            ]),
          ],
    });
    if (!rests) {
      // Most tests are about logging; rests have their own test.
      for (final b in session.blocks) {
        b.restBetweenRoundsS = 0;
        b.restAfterBlockS = 0;
        for (final e in b.exercises) {
          e.switchSidesS = 0;
          e.restAfterExerciseS = 0;
        }
      }
    }
    await repo.save(session, sync: false);
    tester.view
      ..physicalSize =
          const Size(390, 844) // a phone
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionRepositoryProvider.overrideWithValue(repo),
          exercisesProvider.overrideWith((ref, _) => Stream.value(library)),
          knownBandsProvider.overrideWithValue(band_fixtures.bands),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/session/${session.id}',
            routes: [
              GoRoute(
                path: '/session/:id',
                builder: (_, state) =>
                    SessionScreen(id: state.pathParameters['id']!),
              ),
              GoRoute(
                path: '/workouts',
                builder: (_, _) => const Scaffold(body: Text('Workouts')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<Session> stored() async => (await repo.session(session.id))!;

  testWidgets('a band starts at the lightest; Heavier moves up and is logged', (
    tester,
  ) async {
    await open(
      tester,
      blocks: [
        block('Legs', 'circuit', 2, [band_fixtures.banded('Monster walk')]),
      ],
    );
    expect(find.text('Mini loops'), findsOneWidget);
    expect(find.text('Yellow'), findsOneWidget);
    await tester.tap(find.byTooltip('Heavier'));
    await tester.pumpAndSettle();
    expect(find.text('Green'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final saved = await stored();
    expect(saved.blocks.first.exercises.first.sets.single.bandId, 'green');
    expect(
      find.text('Undo Monster walk · 12 reps · Green mini loop'),
      findsOneWidget,
    );
    // Round 2 carries on with green.
    expect(find.text('Green'), findsOneWidget);
  });

  testWidgets('seconds step by 5, or by 1 with the small buttons', (
    tester,
  ) async {
    await open(
      tester,
      blocks: [
        block('Core', 'circuit', 1, [
          exercise(
            'Hollow rock',
            duration: true,
            targetReps: 10,
            targetDurationS: 30,
          ),
        ]),
      ],
    );
    expect(find.text('30'), findsOneWidget);
    await tester.tap(find.text('+5'));
    await tester.pump();
    expect(find.text('35'), findsOneWidget);
    await tester.tap(find.text('−1'));
    await tester.pump();
    expect(find.text('34'), findsOneWidget);
  });

  testWidgets('one Done logs both sides and moves on; Undo takes it back', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.text('Each side'), findsOneWidget);
    expect(find.text('Mobility · Round 1 of 2'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);
    var saved = await stored();
    expect(
      [
        for (final s in saved.blocks.first.exercises.first.sets)
          (s.side, s.reps),
      ],
      [('left', 12), ('right', 12)],
    );

    expect(find.text('Undo Clamshell (each side) · 12 reps'), findsOneWidget);
    await tester.tap(find.textContaining('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.text('Each side'), findsOneWidget);
    saved = await stored();
    expect(saved.blocks.first.exercises.first.sets, isEmpty);
  });

  testWidgets('a double tap on Done logs once and doesn\'t throw', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Done'));
    await tester.tap(find.text('Done')); // before the first has redrawn
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final saved = await stored();
    expect(saved.blocks.first.exercises.first.sets, hasLength(2)); // both sides
    expect(find.text('Undo Clamshell (each side) · 12 reps'), findsOneWidget);
  });

  Exercise libraryLift(String name, String equipment) => Exercise(
    id: 'id-$name',
    name: name,
    custom: false,
    tracksReps: true,
    tracksDuration: false,
    tracksWeight: true,
    tracksDistance: false,
    defaultSides: 'both_together',
    equipment: equipment,
    muscles: const [],
  );

  testWidgets('a barbell lift shows its plates, and switches bars', (
    tester,
  ) async {
    await open(
      tester,
      library: [libraryLift('Deadlift', 'barbell')],
      blocks: [
        block('Lifts', 'straight_sets', 2, [
          exercise(
            'Deadlift',
            weight: true,
            targetReps: 5,
            targetWeight: 185,
            targetWeightUnit: 'lb',
          ),
        ]),
      ],
    );
    expect(find.text('45 lb bar · each side: 45 + 25'), findsOneWidget);
    await tester.tap(find.byTooltip('More').last); // +5 lb
    await tester.pumpAndSettle();
    expect(find.text('45 lb bar · each side: 45 + 25 + 2.5'), findsOneWidget);

    await tester.tap(find.textContaining('45 lb bar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('35 lb'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('35 lb bar · each side: 45 + 25 +'),
      findsOneWidget,
    );

    // After a set at 190: what to change for 200.
    await tester.tap(find.textContaining('35 lb bar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('45 lb'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add '), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add '), findsNothing); // same weight
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    expect(find.text('Add 5 each side'), findsOneWidget);
    expect(
      find.text('45 lb bar · each side: 45 + 25 + 2.5 + 5'),
      findsOneWidget,
    );

    await tester.tap(find.text('kg')); // the gym's plates are in lb
    await tester.pumpAndSettle();
    expect(find.textContaining('each side:'), findsNothing);
  });

  testWidgets('dumbbells go 2.5 lb at a time, then 5', (tester) async {
    await open(
      tester,
      library: [libraryLift('Curl', 'dumbbell')],
      blocks: [
        block('Lifts', 'straight_sets', 2, [
          exercise(
            'Curl',
            weight: true,
            targetReps: 10,
            targetWeight: 22.5,
            targetWeightUnit: 'lb',
          ),
        ]),
      ],
    );
    expect(find.textContaining('each side:'), findsNothing);
    for (final shown in ['25', '30']) {
      await tester.tap(find.byTooltip('More').last);
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
    }
    for (final shown in ['25', '22.5']) {
      await tester.tap(find.byTooltip('Less').last);
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
    }
  });

  testWidgets('change the numbers before Done', (tester) async {
    await open(tester);
    await tester.tap(find.text('Done')); // Clamshell, both sides
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);
    expect(find.text('35'), findsOneWidget); // target weight, in lb

    await tester.tap(find.byTooltip('More').last); // +5 lb
    await tester.pumpAndSettle();
    expect(find.text('40'), findsOneWidget);
    await tester.tap(find.byTooltip('A little more')); // +1 lb
    await tester.pump();
    await tester.tap(find.byTooltip('A little more'));
    await tester.pumpAndSettle();
    expect(find.text('42'), findsOneWidget);
    await tester.tap(find.byTooltip('A little less'));
    await tester.pumpAndSettle();
    expect(find.text('41'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final squat = (await stored()).blocks.first.exercises[1];
    expect(
      [
        squat.sets.single.reps,
        squat.sets.single.weight,
        squat.sets.single.weightUnit,
      ],
      [10, 41.0, 'lb'],
    );
  });

  testWidgets('a change carries on to the next round', (tester) async {
    await open(tester);
    await tester.tap(find.text('Done')); // Clamshell, round 1
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('A little more')); // squat 36 lb
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Mobility · Round 2 of 2'), findsOneWidget);
    await tester.tap(find.text('Done')); // Clamshell, round 2
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);
    expect(find.text('36'), findsOneWidget); // not back to the 35 target
  });

  testWidgets('the count goes up by one exercise, not by side', (tester) async {
    await open(tester);
    // Clamshell (each side) and Goblet squat, 2 rounds: 4 to do.
    expect(find.text('0 of 4'), findsOneWidget);
    await tester.tap(find.text('Done')); // Clamshell, both sides
    await tester.pumpAndSettle();
    expect(find.text('1 of 4'), findsOneWidget);
  });

  testWidgets('the overview shows where you are and can jump', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Overview'));
    await tester.pumpAndSettle();
    // Clamshell is each side, 2 rounds: counted by round, not by side.
    expect(find.text('Now · 0 of 2 done'), findsOneWidget);
    expect(find.text('0 of 2 done'), findsOneWidget);

    await tester.tap(find.text('Goblet squat').last);
    await tester.pumpAndSettle();
    expect(find.text('Mobility · Round 1 of 2'), findsOneWidget);
    expect(find.text('Goblet squat'), findsOneWidget);
    expect((await stored()).current.toString(), 'Goblet squat r1');
  });

  group('targets in the overview', () {
    Future<void> openOverview(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Overview'));
      await tester.pumpAndSettle();
    }

    testWidgets('each exercise says what it needs, loads as they will start', (
      tester,
    ) async {
      await open(
        tester,
        blocks: [
          block('Legs', 'circuit', 2, [
            exercise(
              'Goblet squat',
              weight: true,
              targetReps: 10,
              targetWeight: 35,
              targetWeightUnit: 'lb',
            ),
            {
              ...exercise(
                'Deadlift',
                sides: 'each_side',
                weight: true,
                targetReps: 8,
                last: {'reps': 8, 'weight': 16.0, 'weight_unit': 'kg'},
              ),
              'target_reps_max': 10,
            },
            exercise('Plank', reps: false, duration: true, targetDurationS: 30),
            band_fixtures.banded('Monster walk'),
          ]),
        ],
      );
      await openOverview(tester);
      expect(find.text('10 reps · 35 lb'), findsOneWidget);
      // No target weight: last time's, in your unit.
      expect(find.text('8–10 reps · each side · 35.5 lb'), findsOneWidget);
      expect(find.text('30 s hold'), findsOneWidget);
      expect(find.text('12 reps · Yellow mini loop'), findsOneWidget);
    });

    testWidgets('a weight changed today shows, before and after logging', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Done')); // Clamshell
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More').last);
      await tester.pumpAndSettle();
      await openOverview(tester);
      expect(find.text('10 reps · 40 lb'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await openOverview(tester);
      expect(find.text('10 reps · 40 lb'), findsOneWidget);
    });

    testWidgets('a skipped exercise has none', (tester) async {
      await open(tester);
      await tester.tap(find.text('Skip exercise'));
      await tester.pumpAndSettle();
      await openOverview(tester);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.text('12 reps · each side'), findsNothing);
    });
  });

  group('changing a hold', () {
    Map<String, dynamic> plank({String sides = 'both_together'}) => exercise(
      'Plank',
      sides: sides,
      reps: false,
      duration: true,
      targetDurationS: 30,
    );
    Future<SessionExercise> savedPlank() async => (await stored()).blocks
        .expand((b) => b.exercises)
        .firstWhere((e) => e.exerciseName == 'Plank');

    testWidgets('before Start: saved, and what the timer runs', (tester) async {
      await open(
        tester,
        blocks: [
          block('Core', 'circuit', 2, [plank()]),
        ],
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.tap(find.byTooltip('A little more'));
      await tester.pumpAndSettle();
      expect(find.text('36'), findsOneWidget);
      expect((await savedPlank()).targetDurationS, 36);
      await tester.tap(find.byTooltip('Overview'));
      await tester.pumpAndSettle();
      expect(find.text('36 s hold'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Start'));
      await tester.pump();
      expect(find.text('Seconds'), findsNothing); // counting in
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      await tester.tap(find.byTooltip('Less'));
      await tester.pump();
      expect((await savedPlank()).targetDurationS, 31);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.tap(find.text('Start now'));
      await tester.pump();
      expect(find.text('of 0:31'), findsOneWidget);
      expect(find.text('Seconds'), findsNothing); // holding
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(find.text('Seconds'), findsNothing);
    });

    testWidgets('at least a second; clearing changes nothing', (tester) async {
      await open(
        tester,
        blocks: [
          block('Core', 'circuit', 1, [plank()]),
        ],
      );
      Future<void> type(String text) async {
        await tester.tap(
          find.text((await savedPlank()).targetDurationS.toString()),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      await type('');
      expect((await savedPlank()).targetDurationS, 30);
      await type('0');
      expect((await savedPlank()).targetDurationS, 1);
      expect(find.text('Start'), findsOneWidget); // still a timed hold
    });

    testWidgets('in the rest before it, and before its block', (tester) async {
      for (final sameBlock in [true, false]) {
        final first = exercise('Clamshell', targetReps: 12);
        await open(
          tester,
          rests: true,
          blocks: sameBlock
              ? [
                  block('Core', 'circuit', 1, [first, plank()]),
                ]
              : [
                  block('Warm-up', 'circuit', 1, [first]),
                  block('Core', 'circuit', 1, [plank()]),
                ],
        );
        await tester.tap(find.text('Done'));
        await tester.pump();
        expect(find.text('Next block'), sameBlock ? findsNothing : findsOne);
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        expect((await savedPlank()).targetDurationS, 35);
        if (!sameBlock) expect(find.text('35 s hold'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('typed as the rest runs out: the hold still takes it', (
      tester,
    ) async {
      await open(
        tester,
        rests: true,
        blocks: [
          block('Core', 'circuit', 1, [
            {
              ...exercise('Clamshell', targetReps: 12),
              'rest_after_exercise_s': 1,
            },
            plank(),
          ]),
        ],
      );
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.tap(find.text('30'));
      await tester.pump(const Duration(milliseconds: 500));
      // The timer goes by the real clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Get ready'), findsOneWidget); // behind the dialog
      await tester.enterText(find.byType(TextField), '45');
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect((await savedPlank()).targetDurationS, 45);
      await tester.tap(find.text('Start now'));
      await tester.pump();
      expect(find.text('of 0:45'), findsOneWidget);
    });

    testWidgets('between sides: the side already done keeps its time', (
      tester,
    ) async {
      await open(
        tester,
        rests: true,
        blocks: [
          block('Core', 'circuit', 1, [plank(sides: 'each_side')]),
        ],
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.tap(find.text('Start now'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(find.text('Switch sides'), findsOneWidget);
      final logged = (await savedPlank()).sets.single.durationS;
      await tester.ensureVisible(find.byTooltip('More'));
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      final saved = await savedPlank();
      expect(saved.targetDurationS, 35);
      expect(saved.sets.single.durationS, logged);
      expect(tester.takeException(), isNull);
    });
  });

  group('ending early', () {
    Future<void> openDialog(WidgetTester tester) async {
      await open(tester);
      await tester.tap(find.text('End'));
      await tester.pumpAndSettle();
    }

    Future<void> endWorkout(WidgetTester tester) async {
      await tester.tap(find.text('End workout'));
      await tester.pumpAndSettle();
    }

    testWidgets('a reason and some detail become the note', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('Pain or injury'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), ' left hip ');
      await endWorkout(tester);
      final saved = await stored();
      expect(saved.status, 'completed');
      expect(saved.notes, 'Pain or injury: left hip');
    });

    testWidgets('a reason on its own is enough', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('Out of time'));
      await tester.pump();
      await endWorkout(tester);
      expect((await stored()).notes, 'Out of time');
    });

    testWidgets('tapping a reason again clears it', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('Tired or unwell'));
      await tester.pump();
      await tester.tap(find.text('Tired or unwell'));
      await tester.pump();
      await endWorkout(tester);
      final saved = await stored();
      expect(saved.status, 'completed');
      expect(saved.notes, isNull);
    });

    testWidgets('Keep going leaves the workout running', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('Out of time'));
      await tester.pump();
      await tester.tap(find.text('Keep going'));
      await tester.pumpAndSettle();
      final saved = await stored();
      expect(saved.status, isNot('completed'));
      expect(saved.notes, isNull);
    });

    testWidgets('a note already written is kept', (tester) async {
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
      }
      // The note box is on the all-done screen; Undo goes back from there.
      await tester.enterText(find.byType(TextFormField), 'Slept badly');
      await tester.tap(find.textContaining('Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Out of time'));
      await tester.pump();
      await endWorkout(tester);
      expect((await stored()).notes, 'Slept badly\nOut of time');
    });
  });

  testWidgets('skipping and finishing', (tester) async {
    await open(tester);
    await tester.tap(find.text('Skip exercise'));
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    }
    expect(find.text('All done!'), findsOneWidget);
    await tester.tap(find.text('Finish workout'));
    await tester.pumpAndSettle();

    expect(find.text('Workouts'), findsOneWidget);
    final saved = await stored();
    expect(saved.status, 'completed');
    expect(saved.blocks.first.exercises.first.status, 'skipped');
    expect((await repo.pending()).keys, [session.id]); // waiting for signal
  });

  testWidgets('Undo works back through everything logged', (tester) async {
    await open(tester);
    await tester.tap(find.text('Done')); // Clamshell
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done')); // Goblet squat
    await tester.pumpAndSettle();
    expect(find.text('Undo Goblet squat · 10 reps · 35 lb'), findsOneWidget);
    await tester.tap(find.textContaining('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Undo Clamshell (each side) · 12 reps'), findsOneWidget);
    await tester.tap(find.textContaining('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Undo'), findsNothing);
    expect(find.text('Clamshell'), findsOneWidget);
    final saved = await stored();
    expect(saved.blocks.first.exercises.expand((e) => e.sets), isEmpty);
  });

  testWidgets('undo a skip', (tester) async {
    await open(tester);
    await tester.tap(find.text('Skip exercise'));
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);
    await tester.tap(find.textContaining('Undo skip'));
    await tester.pumpAndSettle();
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.textContaining('Undo'), findsNothing);
    expect((await stored()).blocks.first.exercises.first.status, 'pending');
  });

  testWidgets('End finishes early, after asking', (tester) async {
    await open(tester);
    await tester.tap(find.text('Done')); // Clamshell, both sides
    await tester.pumpAndSettle();

    await tester.tap(find.text('End'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep going'));
    await tester.pumpAndSettle();
    expect(find.text('Goblet squat'), findsOneWidget);

    await tester.tap(find.text('End'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End workout'));
    await tester.pumpAndSettle();
    expect(find.text('Workouts'), findsOneWidget);
    final saved = await stored();
    expect(saved.status, 'completed');
    expect(saved.blocks.first.exercises.first.sets, hasLength(2));
  });

  testWidgets('Done starts the rest; Skip rest moves on', (tester) async {
    await open(tester, rests: true);
    Color? fill(String label) {
      final button = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      return button.style?.backgroundColor?.resolve({});
    }

    final doneFill = fill('Done');
    await tester.tap(find.text('Done')); // Clamshell, both sides
    await tester.pump();
    // Reps: no switch-sides countdown, straight to the rest.
    expect(find.text('Switch sides'), findsNothing);
    expect(find.text('Rest'), findsOneWidget);
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Goblet squat'), findsOneWidget);

    // Not the same button as Done, so a double tap is noticed.
    expect(fill('Skip rest'), isNot(doneFill));

    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(find.byTooltip('Resume'), findsOneWidget);

    await tester.tap(find.text('Skip rest'));
    await tester.pump();
    expect(find.text('Rest'), findsNothing);
    expect(find.text('Done'), findsOneWidget); // reps wait for you
    expect(find.text('Goblet squat'), findsOneWidget);
  });

  testWidgets('the rest between rounds is a slim card, many rounds too', (
    tester,
  ) async {
    await open(
      tester,
      rests: true,
      blocks: [
        block('Core', 'circuit', 12, [exercise('Dead bug', targetReps: 8)]),
      ],
    );
    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(find.text('Round 1 done'), findsOneWidget);
    expect(find.text('Core · Round 2 of 12'), findsOneWidget);
    expect(find.text('Reps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the rest before a new block shows the whole block', (
    tester,
  ) async {
    await open(
      tester,
      rests: true,
      blocks: [
        block('Warm-up', 'circuit', 1, [exercise('Clamshell', targetReps: 12)]),
        block('Upper body', 'circuit', 3, [
          exercise('Kneeling push-up', targetReps: 10),
          exercise(
            'Dumbbell row',
            sides: 'each_side',
            weight: true,
            targetReps: 10,
            targetWeight: 25,
            targetWeightUnit: 'lb',
          ),
        ]),
      ],
    );
    await tester.tap(find.text('Done'));
    await tester.pump();

    expect(find.text('Warm-up done'), findsOneWidget);
    expect(find.text('Next block'), findsOneWidget);
    expect(find.text('Upper body'), findsOneWidget);
    expect(find.text('3 rounds'), findsOneWidget);
    expect(find.text('Kneeling push-up'), findsOneWidget);
    expect(find.text('Dumbbell row'), findsOneWidget);
    expect(find.text('10 reps · each side · 25 lb'), findsOneWidget);
    expect(find.text('Reps'), findsNothing); // numbers wait for the exercise

    await tester.tap(find.text('Skip rest'));
    await tester.pump();
    expect(find.text('Next block'), findsNothing);
    expect(find.text('Reps'), findsOneWidget);
  });

  testWidgets('mute turns the cues off and is remembered', (tester) async {
    await open(tester);
    expect(await SharedPreferencesAsync().getBool('cues_muted'), isNull);
    await tester.tap(find.byTooltip('Mute sounds'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn sounds on'), findsOneWidget);
    expect(await SharedPreferencesAsync().getBool('cues_muted'), isTrue);

    // A new workout screen starts muted.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sessionRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(home: SessionScreen(id: session.id)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn sounds on'), findsOneWidget);
    await tester.tap(find.byTooltip('Turn sounds on'));
    await tester.pumpAndSettle();
    expect(await SharedPreferencesAsync().getBool('cues_muted'), isFalse);
  });

  testWidgets('Swap opens a sheet that says it\'s for today only', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Swap'));
    await tester.pumpAndSettle();
    expect(find.text('Swap Clamshell for…'), findsOneWidget);
    expect(find.text('Today only. PT routine stays the same.'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget); // a phone: from below

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Swap Clamshell for…'), findsNothing);
    expect(find.text('Clamshell'), findsOneWidget); // nothing changed
    expect((await stored()).blocks.first.exercises.first.status, 'pending');
  });

  testWidgets('add an exercise from the overview, with its target', (
    tester,
  ) async {
    final plank = Exercise(
      id: 'id-Plank',
      name: 'Plank',
      custom: false,
      tracksReps: false,
      tracksDuration: true,
      tracksWeight: false,
      tracksDistance: false,
      defaultSides: 'both_together',
      equipment: null,
      muscles: const [],
    );
    await open(tester, library: [plank]);
    await tester.tap(find.byTooltip('Overview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    expect(find.text('Add to Mobility'), findsOneWidget);
    expect(find.text('Today only. PT routine stays the same.'), findsOneWidget);
    await tester.tap(find.text('Plank'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    final save = find.descendant(of: dialog, matching: find.text('Done'));
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Needed for the timer'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextFormField)).first,
      '30',
    );
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(dialog, findsNothing);
    expect(find.text('Clamshell'), findsOneWidget); // still where you were
    final added = (await stored()).blocks.first.exercises.last;
    expect(
      (added.exerciseName, added.targetDurationS, added.leadInS),
      ('Plank', 30, 5),
    );
    expect(added.firstRound, 1);
  });

  group('changed on another device', () {
    /// The server has [copy] as the only unfinished workout, or none.
    void serverHas(Session copy) {
      final json = {...copy.toJson(), 'revision': 5};
      serve = (request) async => switch (request.url.path) {
        '/sessions' => http.Response(
          jsonEncode([
            if (copy.isUnfinished) {'id': copy.id, 'revision': 5},
          ]),
          200,
        ),
        final p when p.endsWith('/resume') => http.Response(
          jsonEncode(json),
          200,
        ),
        _ when request.method == 'PUT' => http.Response(
          jsonEncode({
            ...jsonDecode(request.body) as Map<String, dynamic>,
            'revision': 1,
          }),
          200,
        ),
        _ => http.Response('{"detail": "unexpected"}', 500),
      };
    }

    /// Open the workout, uploaded as usual.
    Future<void> openUploaded(WidgetTester tester) async {
      await open(tester);
      serverHas(session);
      await repo.sync();
    }

    testWidgets('carried on elsewhere: the open workout picks it up', (
      tester,
    ) async {
      await openUploaded(tester);
      expect(find.text('Clamshell'), findsOneWidget);
      final web = Session.fromJson(session.toJson());
      final step = web.current!;
      web.log(step, web.prefill(step)); // both sides of the clamshell
      serverHas(web);
      await repo.pull(force: true);
      await tester.pumpAndSettle();
      expect(
        find.text('Picked up where another device left off.'),
        findsOneWidget,
      );
      expect(find.text('Goblet squat'), findsWidgets);
    });

    testWidgets('finished elsewhere: the open workout closes', (tester) async {
      await openUploaded(tester);
      serverHas(
        Session.fromJson(session.toJson())
          ..status = 'completed'
          ..endedAt = DateTime.now(),
      );
      await repo.pull(force: true);
      await tester.pumpAndSettle();
      expect(find.text('Workouts'), findsOneWidget);
      expect(
        find.text('This workout was finished on another device.'),
        findsOneWidget,
      );
    });
  });
}
