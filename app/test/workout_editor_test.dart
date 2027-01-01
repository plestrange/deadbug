import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/editor/workout_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// A fake API: answers the exercise search and records the saved workout.
class FakeApi {
  final saved = <Map<String, dynamic>>[];

  /// w1, saved: refused as changed elsewhere, then the server fails.
  bool w1Refused = false;

  /// Saving w1 gets a 409 that isn't about versions.
  bool w1Clash = false;

  late final client = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/me') {
        return http.Response(
          jsonEncode({
            'default_weight_unit': 'lb',
            'default_rest_after_exercise_s': 30,
            'default_rest_between_rounds_s': 60,
            'default_rest_after_block_s': 120,
          }),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == '/exercises') {
        return http.Response(jsonEncode([_deadBug]), 200);
      }
      if (request.method == 'GET' && request.url.path == '/workouts/w1') {
        return w1Refused
            ? http.Response('{"detail": "Server error"}', 500)
            : http.Response(
                jsonEncode({
                  'id': 'w1',
                  'name': 'Morning PT',
                  'notes': null,
                  'folder': null,
                  'blocks': <Object>[],
                }),
                200,
              );
      }
      if (request.method == 'PUT' &&
          request.url.path == '/workouts/w1' &&
          w1Clash) {
        return http.Response('{"detail": "Some other conflict"}', 409);
      }
      if (request.method == 'PUT' && request.url.path == '/workouts/w1') {
        w1Refused = true;
        return http.Response(
          '{"detail": "This workout changed since you opened it. Reload to '
          'get the latest version."}',
          409,
        );
      }
      if (request.method == 'GET' && request.url.path == '/workouts/w2') {
        return http.Response(jsonEncode(_evening), 200);
      }
      if (request.method == 'PUT' && request.url.path == '/workouts/w2') {
        saved.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({..._evening, 'id': 'w3'}), 200);
      }
      if (request.method == 'POST' && request.url.path == '/workouts') {
        saved.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'id': 'new-id'}), 201);
      }
      return http.Response('{"detail": "unexpected ${request.url}"}', 500);
    }),
  );

  /// w2: one block, which Morning PT uses too.
  static const _evening = {
    'id': 'w2',
    'name': 'Evening',
    'notes': null,
    'folder': null,
    'blocks': [
      {
        'rounds_override': null,
        'rest_after_block_s_override': null,
        'block': {
          'id': 'b1',
          'name': 'Core',
          'flow': 'circuit',
          'rounds': 2,
          'folder': null,
          'used_in': [
            {'id': 'w2', 'name': 'Evening'},
            {'id': 'w1', 'name': 'Morning PT'},
          ],
          'exercises': [
            {
              'exercise_id': 'e1',
              'exercise_name': 'Dead bug',
              'sides': 'alternating',
              'tracks_reps': true,
              'tracks_duration': false,
              'tracks_weight': false,
              'tracks_distance': false,
              'target_reps': 10,
            },
          ],
        },
      },
    ],
  };

  static const _deadBug = {
    'id': 'e1',
    'name': 'Dead bug',
    'custom': false,
    'tracks_reps': true,
    'tracks_duration': false,
    'tracks_weight': false,
    'tracks_distance': false,
    'default_sides': 'alternating',
    'equipment': null,
    'muscles': <String>[],
  };
}

Widget app(FakeApi api, {String start = '/new'}) {
  // The exercise picker shows the copy saved on the phone first.
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  return ProviderScope(
    overrides: [apiClientProvider.overrideWithValue(api.client)],
    child: MaterialApp.router(
      routerConfig: GoRouter(
        initialLocation: start,
        routes: [
          GoRoute(path: '/new', builder: (_, _) => const WorkoutEditorScreen()),
          GoRoute(
            path: '/w1/edit',
            builder: (_, _) => const WorkoutEditorScreen(id: 'w1'),
          ),
          GoRoute(
            path: '/home',
            builder: (_, _) => const Text('Home'),
            routes: [
              GoRoute(
                path: 'w2/edit',
                builder: (_, _) => const WorkoutEditorScreen(id: 'w2'),
              ),
            ],
          ),
          GoRoute(
            path: '/workouts/:id',
            builder: (_, state) => Text('Saved ${state.pathParameters['id']}'),
          ),
        ],
      ),
    ),
  );
}

void main() {
  // Built mostly on the laptop, but it must work on the phone too.
  for (final (screen, size) in [
    ('laptop', const Size(1000, 1400)),
    ('phone', const Size(360, 740)),
  ]) {
    testWidgets('build a workout with one block and save it ($screen)', (
      tester,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeApi();
      await tester.pumpWidget(app(api));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Workout name'),
        'PT routine',
      );
      await tester.tap(find.text('New block'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Block name'),
        'Core',
      );
      await tester.tap(find.byIcon(Icons.add_circle_outline)); // 2 rounds

      await tester.tap(find.text('Add exercise'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dead bug'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Reps'), '10');
      await tester.ensureVisible(find.text('Weight'));
      await tester.tap(find.text('Weight'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Target (optional)'),
        '12.5',
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      // The account default (lb) is used for a new weight target.
      expect(find.text('10 reps · 12.5 lb · Alternating'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Saved new-id'), findsOneWidget);
      final block = api.saved.single['blocks'].single['block'];
      expect(api.saved.single['name'], 'PT routine');
      expect([block['id'], block['name'], block['rounds']], [null, 'Core', 2]);
      final entry = block['exercises'].single;
      expect(
        [
          entry['exercise_id'],
          entry['target_reps'],
          entry['target_weight'],
          entry['target_weight_unit'],
          entry['sides'],
        ],
        ['e1', 10, 12.5, 'lb', 'alternating'],
      );
    });
  }

  testWidgets('a block can have its own rests', (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Workout name'),
      'PT routine',
    );
    await tester.tap(find.text('New block'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Block name'),
      'Core',
    );

    // Your account default until you choose.
    await tester.tap(find.text('Default (30 s)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('None').last);
    await tester.pumpAndSettle();
    expect(find.text('None'), findsOneWidget);

    // A rest between rounds only once there's more than one.
    expect(find.text('Rest between rounds'), findsNothing);
    await tester.tap(find.byIcon(Icons.add_circle_outline)); // 2 rounds
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default (60 s)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('90 s').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final block = api.saved.single['blocks'].single['block'];
    expect(block['rest_after_exercise_s_override'], 0);
    expect(block['rest_between_rounds_s_override'], 90);
  });

  testWidgets('the rest between two blocks can be changed', (tester) async {
    tester.view
      ..physicalSize =
          const Size(360, 1600) // a phone's width
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApi();
    await tester.pumpWidget(app(api));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Workout name'),
      'PT routine',
    );
    await tester.tap(find.text('New block'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Block name'),
      'Core',
    );
    // No rest after the last block: nothing follows it.
    expect(find.text('Rest between blocks'), findsNothing);

    await tester.tap(find.text('New block'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Block name').last,
      'Legs',
    );
    expect(find.text('Rest between blocks'), findsOneWidget);
    final row = tester.getCenter(find.text('Rest between blocks')).dy;
    expect(row, greaterThan(tester.getCenter(find.text('Core')).dy));
    expect(row, lessThan(tester.getCenter(find.text('Legs')).dy));

    // Your account default until you choose.
    await tester.tap(find.text('Default (120 s)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('180 s').last);
    await tester.pumpAndSettle();
    expect(find.text('180 s'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      [
        for (final b in api.saved.single['blocks'] as List)
          b['rest_after_block_s_override'],
      ],
      [180, null],
    );
  });

  testWidgets('a nameless workout is not sent', (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Give the workout a name'), findsOneWidget);
    expect(api.saved, isEmpty);
  });

  testWidgets('a stale save whose reload fails says so and keeps the edits', (
    tester,
  ) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api, start: '/w1/edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reload'));
    await tester.pumpAndSettle();
    expect(find.text('Server error'), findsOneWidget);
    expect(find.text('Edit workout'), findsOneWidget);
  });

  testWidgets('another 409 keeps the changes and says why', (tester) async {
    final api = FakeApi()..w1Clash = true;
    await tester.pumpWidget(app(api, start: '/w1/edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Workout name'),
      'Renamed here',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Reload'), findsNothing); // no "replaced" dialog
    expect(find.text('Some other conflict'), findsOneWidget);
    expect(find.text('Edit workout'), findsOneWidget);
    expect(find.text('Renamed here'), findsOneWidget); // the change kept
  });

  group('a block another workout uses', () {
    Future<FakeApi> open(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(1000, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeApi();
      await tester.pumpWidget(app(api, start: '/home/w2/edit'));
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('changes it everywhere unless made a separate copy', (
      tester,
    ) async {
      final api = await open(tester);
      expect(
        find.text('Also in Morning PT. Changes apply there too.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Make a separate copy'));
      await tester.pumpAndSettle();
      expect(
        find.text("Separate copy: Morning PT won't change."),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final block = api.saved.single['blocks'][0]['block'] as Map;
      expect((block['id'], block['fork']), ('b1', true));
      expect(find.text('Saved w3'), findsOneWidget);
    });

    testWidgets('a copy made by mistake can be undone', (tester) async {
      final api = await open(tester);
      await tester.tap(find.text('Make a separate copy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(
        find.text('Also in Morning PT. Changes apply there too.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect((api.saved.single['blocks'][0]['block'] as Map)['fork'], false);
    });
  });

  group('leaving', () {
    Future<void> open(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(1000, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(FakeApi(), start: '/home/w2/edit'));
      await tester.pumpAndSettle();
    }

    testWidgets('with nothing changed just goes', (tester) async {
      await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('with changes asks first', (tester) async {
      await open(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Workout name'),
        'Late evening',
      );
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Late evening'), findsOneWidget); // still there

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });
  });
}
