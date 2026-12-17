import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/bands/bands.dart';
import 'package:deadbug/models/hold.dart';
import 'package:deadbug/progress/exercise_progress_screen.dart';
import 'package:deadbug/progress/progress.dart';
import 'package:deadbug/progress/progress_screen.dart';
import 'package:deadbug/progress/rep_max_widgets.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Map<String, dynamic> point(
  int day,
  num value, {
  List<Map<String, dynamic>>? sets,
}) => {
  'session_id': 's$day',
  'started_at': DateTime.utc(2026, 10, day, 15).toIso8601String(),
  'value': value,
  'sets': ?sets,
};

Map<String, dynamic> set(int round, {int? reps, int? seconds}) => {
  'id': 'set-$round',
  'round': round,
  'reps': reps,
  'duration_s': seconds,
  'completed_at': DateTime.utc(2026, 10, 1).toIso8601String(),
};

final clamshell = {
  'exercise_id': 'clamshell',
  'name': 'Clamshell',
  'measure': 'reps',
  'weight_unit': null,
  'points': [point(14, 12), point(16, 12), point(18, 15)],
};
final plank = {
  'exercise_id': 'plank',
  'name': 'Side plank',
  'measure': 'duration',
  'weight_unit': null,
  'points': [point(14, 45), point(16, 30)],
};
final squat = {
  'exercise_id': 'squat',
  'name': 'Goblet squat',
  'measure': 'weight',
  'weight_unit': 'lb',
  'points': [point(16, 35.5)],
};

/// Each path's query, as last asked for.
final queries = <String, Map<String, String>>{};

ApiClient api(Map<String, Object> responses) => ApiClient(
  baseUrl: 'http://api',
  apiKey: 'key',
  httpClient: MockClient((request) async {
    queries[request.url.path] = request.url.queryParameters;
    final body = responses[request.url.path];
    return body == null
        ? http.Response('{"detail": "Not found"}', 404)
        : http.Response(jsonEncode(body), 200);
  }),
);

Future<void> show(
  WidgetTester tester,
  ApiClient client,
  String location,
) async {
  tester.view
    ..physicalSize = const Size(390, 844)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(client),
        sessionRepositoryProvider.overrideWithValue(
          SessionRepository(client, LocalStore(SharedPreferencesAsync())),
        ),
      ],
      child: MaterialApp.router(
        routerConfig: GoRouter(
          initialLocation: location,
          routes: [
            GoRoute(
              path: '/progress',
              builder: (_, _) => const ProgressScreen(),
              routes: [
                GoRoute(
                  path: 'rep-maxes',
                  builder: (_, _) => const RepMaxesScreen(),
                ),
                GoRoute(
                  path: ':id',
                  builder: (_, state) => ExerciseProgressScreen(
                    exerciseId: state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
            GoRoute(
              path: '/history/:id',
              builder: (_, state) =>
                  Text('Workout ${state.pathParameters['id']}'),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('reps with a hold in each', () {
    ExerciseProgress line({
      bool held = false,
      String measure = 'reps',
      String? resistance,
    }) => ExerciseProgress.fromJson({
      'exercise_id': 'e1',
      'name': 'Bird dog',
      'measure': measure,
      'resistance': resistance,
      'held': held,
      'points': [
        {
          'session_id': 's1',
          'started_at': '2026-12-10T10:00:00Z',
          'value': 10,
          'reps': 3,
          'duration_s': 10,
        },
      ],
    });

    test('lines are named by whether each rep was held', () {
      expect(line(held: true, measure: 'duration').lineName, 'Hold each rep');
      expect(line().lineName, 'Reps');
      expect(
        line(
          held: true,
          measure: 'duration',
          resistance: 'bodyweight',
        ).lineName,
        'Bodyweight, hold each rep',
      );
      expect(
        line(measure: 'weight', resistance: 'kettlebell').lineName,
        'Kettlebell',
      );
    });

    test('a held workout shows its hold and the reps at it', () {
      final held = line(held: true, measure: 'duration');
      expect(held.show(held.points.single, Bands.empty), '10 s × 3');
    });

    test('hold wording', () {
      expect(holdTarget(10, withReps: true), 'hold each rep 10 s');
      expect(holdTarget(30, withReps: false), '30 s hold');
      expect(holdDone(10, withReps: true), '(10 s each)');
      expect(holdField(withReps: true), 'Hold each rep');
    });
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('ExerciseProgress', () {
    test('best, trend and how values read', () {
      final reps = ExerciseProgress.fromJson(clamshell);
      final hold = ExerciseProgress.fromJson(plank);
      final weight = ExerciseProgress.fromJson(squat);
      expect((reps.best, reps.trend), (15, Trend.up));
      expect((hold.best, hold.trend), (45, Trend.down));
      expect(weight.trend, Trend.flat); // only done once
      expect(
        [reps.format(15), hold.format(30), weight.format(35.5)],
        ['15 reps', '30 s', '35.5 lb'],
      );
    });
  });

  testWidgets('the list shows each exercise\'s latest and best', (
    tester,
  ) async {
    await show(
      tester,
      api({
        '/progress': [clamshell, plank, squat],
      }),
      '/progress',
    );
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.text('Best 15 reps · last Oct 18'), findsOneWidget);
    expect(find.text('30 s'), findsOneWidget); // the plank's latest
    expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    expect(find.text('35.5 lb'), findsOneWidget);

    await tester.tap(find.text('Clamshell'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseProgressScreen), findsOneWidget);
  });

  testWidgets('nothing logged yet', (tester) async {
    await show(tester, api({'/progress': []}), '/progress');
    expect(
      find.text('Finish a workout to see your progress here.'),
      findsOneWidget,
    );
  });

  testWidgets('one exercise: stats, chart and every time, newest first', (
    tester,
  ) async {
    final detail = {
      ...clamshell,
      'points': [
        point(14, 12, sets: [set(1, reps: 12), set(2, reps: 12)]),
        point(18, 15, sets: [set(1, reps: 15), set(2, reps: 14)]),
      ],
    };
    await show(
      tester,
      api({'/progress/clamshell': detail}),
      '/progress/clamshell',
    );
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.text('2 times'), findsOneWidget);
    expect(find.byType(ProgressChart), findsOneWidget);
    final dates = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => (t.title as Text).data)
        .toList();
    expect(dates, ['Sun, Oct 18', 'Wed, Oct 14']);
    expect(find.text('15 reps · 14 reps'), findsOneWidget);
    expect(find.text('12 reps × 2'), findsOneWidget);

    await tester.tap(find.text('Wed, Oct 14'));
    await tester.pumpAndSettle();
    expect(find.text('Workout s14'), findsOneWidget);
  });

  testWidgets('an exercise not logged yet', (tester) async {
    await show(
      tester,
      api({
        '/progress/plank': {...plank, 'points': <dynamic>[]},
      }),
      '/progress/plank',
    );
    expect(find.textContaining('Not logged yet'), findsOneWidget);
  });

  group('lifting', () {
    Map<String, dynamic> lb(int round, int reps, double weight) => {
      ...set(round, reps: reps),
      'weight': weight,
      'weight_unit': 'lb',
    };
    final detail = {
      ...squat,
      'points': [
        {
          ...point(14, 110, sets: [lb(1, 5, 100), lb(2, 3, 110)]),
          'estimated_1rm': 121,
          'volume': 830,
        },
        {
          ...point(18, 185, sets: [lb(1, 5, 185)]),
          'estimated_1rm': 215.83,
          'volume': 925,
        },
      ],
      'rep_maxes': [
        {
          'reps': 1,
          'weight': 225,
          'rep_max_id': 'm1',
          'achieved_on': '2026-01-05',
        },
        {
          'reps': 3,
          'weight': 185,
          'session_id': 's18',
          'started_at': DateTime.utc(2026, 10, 18, 15).toIso8601String(),
        },
      ],
    };

    test('a line charting its estimates leaves out workouts without one', () {
      final p = ExerciseProgress.fromJson({
        ...detail,
        'points': [
          {...point(14, 60), 'estimated_1rm': null, 'volume': 900},
          {...point(16, 100), 'estimated_1rm': 116.67, 'volume': 500},
        ],
      });
      expect(p.charting((p) => p.estimated1rm).points.map((p) => p.value), [
        116.67,
      ]);
      expect(p.bestEstimate, 116.67);
      expect(wholeWithCommas(3240), '3,240');
      expect(wholeWithCommas(925), '925');
    });

    testWidgets('a lift: estimated 1RM, volume and rep maxes', (tester) async {
      await show(tester, api({'/progress/squat': detail}), '/progress/squat');
      expect(find.text('Est. 1RM'), findsOneWidget);
      expect(find.text('215.83 lb'), findsOneWidget);
      expect(find.text('Estimated 1RM each workout (lb)'), findsOneWidget);
      expect(find.textContaining('Volume each workout'), findsOneWidget);
      expect(find.byType(ProgressChart), findsNWidgets(2));
      await tester.scrollUntilVisible(find.text('Rep maxes'), 200);
      expect(find.text('Rep maxes'), findsOneWidget);
      expect(find.text('225 lb'), findsOneWidget);
      expect(find.text('Jan 5, 2026 · added'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.textContaining('volume 830 lb'),
        200,
      );
      expect(find.textContaining('volume 830 lb'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('3 reps'), -100);
      await tester.tap(find.text('3 reps'));
      await tester.pumpAndSettle();
      expect(find.text('Workout s18'), findsOneWidget);
    });

    testWidgets('the rep maxes screen lists every lift', (tester) async {
      await show(
        tester,
        api({
          '/rep-maxes': [
            {
              'exercise_id': 'squat',
              'name': 'Goblet squat',
              'latest': '2026-10-18',
              'lines': [
                {
                  'resistance': 'dumbbell',
                  'weight_unit': 'lb',
                  'rep_maxes': detail['rep_maxes'],
                },
                {
                  'resistance': 'kettlebell',
                  'weight_unit': 'lb',
                  'rep_maxes': [
                    {
                      'reps': 5,
                      'weight': 53,
                      'rep_max_id': 'm2',
                      'achieved_on': '2026-02-01',
                    },
                  ],
                },
              ],
            },
          ],
          '/progress/squat': detail,
        }),
        '/progress/rep-maxes',
      );
      expect(find.text('Goblet squat'), findsOneWidget);
      expect(find.text('Kettlebell'), findsOneWidget);
      expect(find.text('1RM 225 lb'), findsOneWidget);
      expect(find.text('5RM 53 lb'), findsOneWidget);

      await tester.tap(find.text('Goblet squat'));
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseProgressScreen), findsOneWidget);

      // Both ask by this phone's day, to date maxes from workouts.
      final offset = '${DateTime.now().timeZoneOffset.inSeconds}';
      expect(queries['/rep-maxes'], {'utc_offset_s': offset});
      expect(queries['/progress/squat'], {'utc_offset_s': offset});
    });

    testWidgets('Progress links to rep maxes', (tester) async {
      await show(
        tester,
        api({
          '/progress': [squat],
          '/rep-maxes': [],
        }),
        '/progress',
      );
      await tester.tap(find.text('Rep maxes'));
      await tester.pumpAndSettle();
      expect(find.textContaining('add a max'), findsOneWidget);
    });
  });
}
