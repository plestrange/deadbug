import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/progress/exercise_progress_screen.dart';
import 'package:deadbug/progress/progress.dart';
import 'package:deadbug/progress/progress_screen.dart';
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

Map<String, dynamic> point(int day, num value, {List<Map>? sets}) => {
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

ApiClient api(Map<String, Object> responses) => ApiClient(
  baseUrl: 'http://api',
  apiKey: 'key',
  httpClient: MockClient((request) async {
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
        '/progress/plank': {...plank, 'points': []},
      }),
      '/progress/plank',
    );
    expect(find.textContaining('Not logged yet'), findsOneWidget);
  });
}
