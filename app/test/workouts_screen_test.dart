import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/models/workout.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/screens/workouts_screen.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:deadbug/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'flow_test.dart' show block, exercise;

Map<String, dynamic> template(String id, String name, List<Map<String, dynamic>> blocks) =>
    {'workout_id': id, 'name': name, 'default_weight_unit': 'lb', 'blocks': blocks};

void main() {
  testWidgets('cards show each workout\'s blocks, offline, and Resume', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient(
        (_) async => throw http.ClientException('offline'),
      ),
    );
    final store = LocalStore(SharedPreferencesAsync());
    final repo = SessionRepository(api, store);

    // Both workouts use the same stretch block.
    final stretch = block('Static stretch', 'circuit', 2, [
      exercise('Hamstring stretch', sides: 'each_side'),
      exercise("Child's pose"),
    ])..['source_block_id'] = 'b-stretch';
    final morning = template('w1', 'Morning PT', [
      stretch,
      block('Core strength', 'circuit', 3, [
        exercise('Dead bug'),
        exercise('Bird dog'),
      ])..['source_block_id'] = 'b-core',
    ]);
    await store.saveTemplate(morning);
    await store.saveTemplate(
      template('w2', 'Lower back PT', [
        stretch,
        block('Glute strength', 'straight_sets', 3, [
          exercise('Glute bridge'),
        ])..['source_block_id'] = 'b-glute',
      ]),
    );
    final paused = Session.start(morning)..status = 'paused';

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          sessionRepositoryProvider.overrideWithValue(repo),
          workoutsProvider.overrideWith(
            (ref) => Stream.value([
              WorkoutSummary(id: 'w1', name: 'Morning PT'),
              WorkoutSummary(id: 'w2', name: 'Lower back PT'),
            ]),
          ),
          unfinishedSessionsProvider.overrideWith((ref) => [paused]),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const WorkoutsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Resume Morning PT'), findsOneWidget);
    expect(
      find.text('Paused · Static stretch, round 1 of 2'),
      findsOneWidget,
    );
    expect(find.text('2 blocks · 4 exercises'), findsOneWidget);
    expect(find.text('2 blocks · 3 exercises'), findsOneWidget);
    expect(find.text('Static stretch'), findsNWidgets(2));
    expect(find.text('Shared'), findsNWidgets(2)); // only the stretch block
    expect(find.text('Straight sets × 3'), findsOneWidget);
    expect(find.text('Start'), findsNWidgets(2));
  });

  testWidgets('long press a card to archive or delete it', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final calls = <String>[];
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.method != 'GET' &&
            request.url.path.startsWith('/workouts/w1')) {
          calls.add('${request.method} ${request.url.path}');
          return http.Response('', 204);
        }
        throw http.ClientException('offline');
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          sessionRepositoryProvider.overrideWithValue(
            SessionRepository(api, LocalStore(SharedPreferencesAsync())),
          ),
          workoutsProvider.overrideWith(
            (ref) =>
                Stream.value([WorkoutSummary(id: 'w1', name: 'Morning PT')]),
          ),
          unfinishedSessionsProvider.overrideWith((ref) => []),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const WorkoutsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Morning PT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(calls, ['POST /workouts/w1/archive']);
    expect(find.text('Archived Morning PT'), findsOneWidget);

    // Deleting asks first.
    await tester.longPress(find.text('Morning PT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Morning PT?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(calls.last, 'DELETE /workouts/w1');
  });
}
