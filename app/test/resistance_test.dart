import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/bands/bands.dart';
import 'package:deadbug/editor/draft.dart';
import 'package:deadbug/editor/entry_dialog.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/models/exercise.dart';
import 'package:deadbug/progress/exercise_progress_screen.dart';
import 'package:deadbug/progress/progress.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:deadbug/sessions/session_screen.dart';
import 'package:deadbug/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'bands_test.dart' show bands;
import 'flow_test.dart' as flow;

/// A squat the workout does with a 20 lb dumbbell; you've also used a
/// kettlebell.
Map<String, dynamic> squat() => {
  ...flow.exercise(
    'Squat',
    weight: true,
    targetReps: 10,
    targetWeight: 20,
    targetWeightUnit: 'lb',
  ),
  'resistance': 'dumbbell',
  'resistances': ['bodyweight', 'dumbbell', 'kettlebell', 'band'],
  'last': {'reps': 10, 'weight': 20, 'weight_unit': 'lb'},
  'lasts': {
    'dumbbell': {'reps': 10, 'weight': 20, 'weight_unit': 'lb'},
    'kettlebell': {'reps': 8, 'weight': 35, 'weight_unit': 'lb'},
  },
};

Session session() => flow.session([
  flow.block('Legs', 'circuit', 3, [squat()]),
]);

Exercise libraryExercise(String id, String name, {String? group}) =>
    Exercise.fromJson({
      'id': id,
      'name': name,
      'custom': false,
      'tracks_reps': true,
      'tracks_duration': false,
      'tracks_weight': true,
      'tracks_distance': false,
      'default_sides': 'both_together',
      'equipment': id,
      'muscles': <String>[],
      'link_group': group,
    });

Map<String, dynamic> line(
  String resistance,
  String measure,
  List<(int, double)> points,
) => {
  'resistance': resistance,
  'measure': measure,
  'weight_unit': measure == 'weight' ? 'lb' : null,
  'points': [
    for (final (day, value) in points)
      {
        'session_id': 's$day',
        'started_at': DateTime.utc(2026, 10, day, 15).toIso8601String(),
        'value': value,
        'sets': [
          {
            'id': '$resistance$day',
            'round': 1,
            'reps': measure == 'weight' ? 10 : value.toInt(),
            'weight': measure == 'weight' ? value : null,
            'weight_unit': measure == 'weight' ? 'lb' : null,
            'resistance': resistance,
            'completed_at': DateTime.utc(2026, 10, day, 15).toIso8601String(),
          },
        ],
      },
  ],
};

Map<String, dynamic> progressJson() {
  final lines = [
    line('kettlebell', 'weight', [(5, 26), (12, 35), (26, 35)]),
    line('dumbbell', 'weight', [(1, 15), (8, 20), (19, 25), (26, 25)]),
    line('bodyweight', 'reps', [(3, 12), (15, 15)]),
  ];
  return {
    ...lines.first,
    'exercise_id': 'squat',
    'name': 'Squat',
    'lines': lines,
  };
}

Future<SessionRepository> open(
  WidgetTester tester,
  Widget Function(Session) home,
) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  tester.view
    ..physicalSize = const Size(390, 844)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient(
      (r) async => r.url.path == '/progress/squat'
          ? http.Response(jsonEncode(progressJson()), 200)
          : throw http.ClientException('offline'),
    ),
  );
  final repo = SessionRepository(api, LocalStore(SharedPreferencesAsync()));
  final s = session();
  await repo.save(s, sync: false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        sessionRepositoryProvider.overrideWithValue(repo),
        knownBandsProvider.overrideWithValue(bands),
        exercisesProvider.overrideWith(
          (ref, _) => Stream.value([
            libraryExercise('bench', 'Bench press'),
            libraryExercise('id-Squat', 'Squat', group: 'squat'),
            libraryExercise('barbell', 'Barbell squat', group: 'squat'),
          ]),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        home: home(s),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('switching', () {
    test('keeps the reps and takes that one\'s last weight', () {
      final s = session();
      final e = s.current!.exercise;
      expect(s.prefill(s.current!).weight, 20);
      e.switchTo('kettlebell');
      final values = s.prefill(s.current!);
      expect((values.reps, values.weight), (10, 35));
      final log = s.log(s.current!, values).single;
      expect(log.resistance, 'kettlebell');
      // It lasts: round 2 is the kettlebell too.
      expect(s.prefill(s.current!).weight, 35);
      // Back to the dumbbell, and its target is back.
      e.switchTo('dumbbell');
      expect(s.prefill(s.current!).weight, 20);
    });

    test('bodyweight has no weight', () {
      final s = session();
      s.current!.exercise.switchTo('bodyweight');
      final values = s.prefill(s.current!);
      expect((values.reps, values.weight, values.weightUnit), (10, null, null));
    });

    test('survives being saved', () {
      final s = session()..blocks.first.exercises.first.switchTo('kettlebell');
      final e = Session.fromJson(jsonDecode(jsonEncode(s.toJson())))
          .blocks
          .first
          .exercises
          .first;
      expect((e.resistance, e.plannedResistance), ('kettlebell', 'dumbbell'));
      expect(e.last?.weight, 35);
      expect(e.weightTarget, null);
    });

    test('a swap keeps what you\'re using if it can', () {
      SessionExercise swapTo(List<String> resistances) {
        final s = session();
        final e = s.current!.exercise..switchTo('kettlebell');
        return s.swap(
          e,
          exerciseId: 'lunge',
          exerciseName: 'Lunge',
          tracksReps: true,
          tracksDuration: false,
          tracksWeight: false,
          sides: 'both_together',
          resistance: 'bodyweight',
          resistances: resistances,
        );
      }

      final lunge = swapTo(['bodyweight', 'kettlebell']);
      expect((lunge.resistance, lunge.tracksWeight), ('kettlebell', true));
      final jump = swapTo(['bodyweight']);
      expect((jump.resistance, jump.tracksWeight), ('bodyweight', false));
    });
  });

  testWidgets('the workout screen offers what you\'ve used, then More', (
    tester,
  ) async {
    late String id;
    final repo = await open(tester, (s) => SessionScreen(id: id = s.id));
    expect(find.text('Dumbbell'), findsOneWidget);
    expect(find.text('Bodyweight'), findsNothing);
    await tester.tap(find.text('Kettlebell'));
    await tester.pumpAndSettle();
    expect(find.text('35'), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bodyweight'));
    await tester.pumpAndSettle();
    expect(find.text('Weight'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Undo Squat · 10 reps · Bodyweight'), findsOneWidget);
    final e = (await repo.session(id))!.blocks.first.exercises.first;
    expect(e.sets.single.resistance, 'bodyweight');
    expect(e.sets.single.weight, null);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Swap lists the same movement first', (tester) async {
    await open(tester, (s) => SessionScreen(id: s.id));
    await tester.tap(find.text('Swap'));
    await tester.pumpAndSettle();
    expect(find.text('Same movement'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Barbell squat').first).dy,
      lessThan(tester.getTopLeft(find.text('Bench press')).dy),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a workout\'s entry says what it starts with', (tester) async {
    final entry = EntryDraft.fromJson(squat());
    await open(
      tester,
      (_) => Builder(
        builder: (context) => TextButton(
          onPressed: () => editEntry(context, entry),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bodyweight'));
    await tester.pumpAndSettle();
    expect(find.text('Target (optional)'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final json = entry.toJson();
    expect(json['resistance'], 'bodyweight');
    expect((json['tracks_weight'], json['target_weight']), (false, null));
  });

  testWidgets('progress has a line for each', (tester) async {
    await open(
      tester,
      (_) => const ExerciseProgressScreen(exerciseId: 'squat'),
    );
    expect(find.byType(ProgressChart), findsNWidgets(2));
    expect(find.text('Kettlebell'), findsOneWidget);
    expect(find.text('Best 15 reps · last 15 reps'), findsOneWidget);
    expect(find.text('8 times'), findsOneWidget);
  });

  test('history says what each set was done with', () {
    final workouts = ExerciseProgress.fromJson(progressJson()).workouts;
    expect(
      describeSetList(workouts.last.sets),
      '10 reps 35 lb kettlebell · 10 reps 25 lb dumbbell',
    );
    expect(describeSetList(workouts[1].sets), '12 reps bodyweight');
  });
}
