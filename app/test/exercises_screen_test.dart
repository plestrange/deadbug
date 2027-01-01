import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/screens/exercises_screen.dart';
import 'package:deadbug/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Map<String, dynamic> exercise(
  String id,
  String name, {
  bool custom = false,
  bool reps = true,
  bool duration = false,
  String sides = 'both_together',
  String? equipment,
  List<String> muscles = const [],
}) => {
  'id': id,
  'name': name,
  'custom': custom,
  'tracks_reps': reps,
  'tracks_duration': duration,
  'tracks_weight': false,
  'tracks_distance': false,
  'default_sides': sides,
  'equipment': equipment,
  'muscles': muscles,
};

void main() {
  testWidgets('cards show best and trend; chips filter the list', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        final body = switch (request.url.path) {
          '/exercises' => [
            exercise(
              'e1',
              'Dead bug',
              sides: 'alternating',
              muscles: ['abdominals'],
            ),
            exercise(
              'e2',
              'Side plank',
              reps: false,
              duration: true,
              sides: 'each_side',
              muscles: ['abdominals'],
            ),
            exercise(
              'e3',
              'Banded clamshell',
              custom: true,
              equipment: 'Band',
              muscles: ['glutes'],
            ),
          ],
          '/progress' => [
            {
              'exercise_id': 'e1',
              'name': 'Dead bug',
              'measure': 'reps',
              'weight_unit': null,
              'points': [
                for (final (i, v) in [8, 10, 12].indexed)
                  {
                    'session_id': 's$i',
                    'started_at': '2026-10-${10 + i}T15:00:00Z',
                    'value': v,
                  },
              ],
            },
          ],
          _ => throw StateError('unexpected ${request.url}'),
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const ExercisesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reps · Alternating'), findsOneWidget);
    expect(find.text('Time · Each side'), findsOneWidget);
    expect(find.text('12 reps'), findsOneWidget); // Dead bug's best
    expect(find.text('Mine'), findsNWidgets(2)); // the chip and the tag
    expect(find.text('free-exercise-db'), findsNWidgets(2)); // the built-ins

    await tester.tap(find.widgetWithText(ChoiceChip, 'Logged'));
    await tester.pumpAndSettle();
    expect(find.text('Dead bug'), findsOneWidget);
    expect(find.text('Side plank'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Glutes'));
    await tester.pumpAndSettle();
    expect(find.text('Banded clamshell'), findsOneWidget);
    expect(find.text('Dead bug'), findsNothing);
  });

  testWidgets('every muscle has a chip, whatever you search for', (
    tester,
  ) async {
    // Wide enough for the whole row: chips off screen aren't built.
    tester.view.physicalSize = const Size(3000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    const common = [
      'shoulders',
      'hamstrings',
      'glutes',
      'quadriceps',
      'triceps',
      'calves',
      'abdominals',
      'chest',
    ];
    final library = [
      exercise('e1', 'Burpee', muscles: common),
      exercise('e2', 'Bear crawl', muscles: common),
      exercise('e3', 'Clamshell', custom: true, muscles: ['abductors']),
    ];
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        final search = request.url.queryParameters['search'] ?? '';
        final body = switch (request.url.path) {
          '/exercises' => [
            for (final e in library)
              if ((e['name'] as String).toLowerCase().contains(search)) e,
          ],
          '/progress' => <Object>[],
          _ => throw StateError('unexpected ${request.url}'),
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const ExercisesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    List<String> chips() => [
      for (final c in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)))
        (c.label as Text).data!,
    ];
    const all = [
      'All',
      'Mine',
      'Abdominals',
      'Abductors',
      'Calves',
      'Chest',
      'Glutes',
      'Hamstrings',
      'Quadriceps',
      'Shoulders',
      'Triceps',
    ];
    expect(chips(), all);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Abductors'));
    await tester.pumpAndSettle();
    expect(find.text('Clamshell'), findsOneWidget);
    expect(find.text('Burpee'), findsNothing);

    // Nothing found has abductors; the chip that says why stays, selected.
    await tester.enterText(find.byType(TextField), 'burpee');
    await tester.pumpAndSettle();
    expect(find.text('No exercises found'), findsOneWidget);
    expect(chips(), all);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Abductors'))
          .selected,
      isTrue,
    );

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(chips(), all);
    expect(find.text('Clamshell'), findsOneWidget);
  });

  testWidgets('the chips drag with a mouse; a nameless muscle has none', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode([
            if (request.url.path == '/exercises')
              exercise(
                'e1',
                'Burpee',
                muscles: ['', for (var i = 10; i < 40; i++) 'muscle $i'],
              ),
          ]),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const ExercisesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final first = find.widgetWithText(ChoiceChip, 'Muscle 10');
    final before = tester.getCenter(first).dx;
    await tester.drag(
      first,
      const Offset(-100, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(first).dx, lessThan(before));
  });
}
