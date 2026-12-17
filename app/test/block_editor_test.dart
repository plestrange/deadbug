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

/// A fake API with one shared block, recording what's saved.
class FakeApi {
  final saved = <(String, String, Map<String, dynamic>)>[];
  final deleted = <String>[];

  /// b1 was edited elsewhere into b3 (5 rounds): saving b1 is refused.
  bool b1Stale = false;

  /// ...and b3 was then deleted.
  bool b3Deleted = false;

  /// ...or the server fails when asked for it.
  bool b3Fails = false;

  /// b1 was deleted elsewhere, unedited.
  bool b1Deleted = false;

  /// Saving b1 gets a 409 that isn't about versions.
  bool b1Clash = false;

  late final client = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path == '/me') {
        return http.Response(
          jsonEncode({
            'default_weight_unit': 'lb',
            'default_rest_after_exercise_s': 30,
            'default_rest_between_rounds_s': 60,
          }),
          200,
        );
      }
      if (request.method == 'GET' && path == '/exercises') {
        return http.Response(jsonEncode([_deadBug]), 200);
      }
      if (request.method == 'GET' && path == '/blocks/b1') {
        return http.Response(
          jsonEncode({..._core, if (b1Stale) 'superseded_by': 'b3'}),
          200,
        );
      }
      if (request.method == 'GET' && path == '/blocks/b3') {
        if (b3Fails) return http.Response('{"detail": "Server error"}', 500);
        return b3Deleted
            ? http.Response('{"detail": "Block not found"}', 404)
            : http.Response(
                jsonEncode({..._core, 'id': 'b3', 'rounds': 5}),
                200,
              );
      }
      if (request.method == 'PUT' && path == '/blocks/b1' && b1Clash) {
        return http.Response('{"detail": "Some other conflict"}', 409);
      }
      if (request.method == 'PUT' && path == '/blocks/b1' && b1Deleted) {
        return http.Response('{"detail": "Block not found"}', 404);
      }
      if (request.method == 'PUT' && path == '/blocks/b1' && b1Stale) {
        return http.Response(
          // Known by its code, whatever the words (the workout editor's test
          // has an older API's plain text).
          '{"detail": {"message": "This block was changed elsewhere.", '
          '"code": "stale_version"}}',
          409,
        );
      }
      if (request.method == 'GET' && path == '/blocks/b2') {
        return http.Response(jsonEncode(_spare), 200);
      }
      if (request.method == 'DELETE' && path.startsWith('/blocks/')) {
        deleted.add(path);
        return http.Response('', 204);
      }
      if (request.method == 'POST' && path == '/blocks' ||
          request.method == 'PUT' &&
              (path == '/blocks/b1' || path == '/blocks/b3')) {
        saved.add((request.method, path, jsonDecode(request.body)));
        return http.Response(jsonEncode(_core), 200);
      }
      return http.Response('{"detail": "unexpected ${request.url}"}', 500);
    }),
  );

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

  /// In no workout, so it can be deleted.
  static final _spare = {
    ..._core,
    'id': 'b2',
    'name': 'Spare stretches',
    'used_in': <Object>[],
  };

  static const _core = {
    'id': 'b1',
    'name': 'Core strength',
    'flow': 'circuit',
    'rounds': 3,
    'lead_in_s_override': null,
    'switch_sides_s_override': null,
    'rest_after_exercise_s_override': null,
    'rest_between_rounds_s_override': null,
    'used_in': [
      {'id': 'w1', 'name': 'Morning PT'},
      {'id': 'w2', 'name': 'Lower back PT'},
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
        'target_reps_max': null,
        'target_duration_s': null,
        'target_weight': null,
        'target_weight_unit': null,
        'notes': null,
        'lead_in_s_override': null,
        'switch_sides_s_override': null,
        'rest_after_exercise_s_override': null,
      },
    ],
  };
}

Widget app(FakeApi api, String start) {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  return ProviderScope(
    overrides: [apiClientProvider.overrideWithValue(api.client)],
    child: MaterialApp.router(
      routerConfig: GoRouter(
        initialLocation: start,
        routes: [
          GoRoute(
            path: '/blocks/new',
            builder: (_, _) => const BlockEditorScreen(),
          ),
          GoRoute(
            path: '/blocks/:id/edit',
            builder: (_, state) =>
                BlockEditorScreen(id: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/workouts/blocks/:id/edit',
            builder: (_, state) =>
                BlockEditorScreen(id: state.pathParameters['id']!),
          ),
          GoRoute(path: '/workouts', builder: (_, _) => const Text('Workouts')),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('make a block on its own', (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api, '/blocks/new'));
    await tester.pumpAndSettle();
    expect(find.text('New block'), findsOneWidget);
    // Nothing that only makes sense inside a workout.
    expect(find.byType(PopupMenuButton<String>), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextField, 'Block name'),
      'Core',
    );
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dead bug'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Reps'), '10');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Workouts'), findsOneWidget); // back to the list
    final (method, path, body) = api.saved.single;
    expect(
      [method, path, body['id'], body['name']],
      ['POST', '/blocks', null, 'Core'],
    );
    expect(body['exercises'].single['target_reps'], 10);
  });

  testWidgets('change a shared block: it says which workouts it changes', (
    tester,
  ) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api, '/blocks/b1/edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit block'), findsOneWidget);
    expect(
      find.text('Used in Morning PT, Lower back PT. Changes apply there too.'),
      findsOneWidget,
    );
    expect(find.text('Make a separate copy'), findsNothing);

    await tester.tap(find.byIcon(Icons.add_circle_outline)); // 4 rounds
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final (method, path, body) = api.saved.single;
    expect(
      [method, path, body['id'], body['fork'], body['rounds']],
      ['PUT', '/blocks/b1', 'b1', false, 4],
    );
  });

  group('changed elsewhere since it opened', () {
    Future<void> saveStale(WidgetTester tester, FakeApi api) async {
      await tester.pumpWidget(app(api, '/blocks/b1/edit'));
      await tester.pumpAndSettle();
      api.b1Stale = true;
      await tester.tap(find.byIcon(Icons.add_circle_outline)); // 4 rounds
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Not saved'), findsOneWidget);
      expect(
        find.textContaining('This block was changed elsewhere.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();
    }

    testWidgets('reloads the latest version, which then saves', (tester) async {
      final api = FakeApi();
      await saveStale(tester, api);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('Edit block'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final (method, path, body) = api.saved.single;
      // The latest version as it is: the stale edit (4 rounds) is gone.
      expect([method, path, body['rounds']], ['PUT', '/blocks/b3', 5]);
    });

    testWidgets('the latest can\'t be fetched: the changes stay', (
      tester,
    ) async {
      final api = FakeApi()..b3Fails = true;
      await saveStale(tester, api);
      expect(find.text('Server error'), findsOneWidget); // the snackbar
      expect(find.text('Edit block'), findsOneWidget);
      await tester.binding.handlePopRoute(); // back
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
    });

    testWidgets('deleted without being edited: says so', (tester) async {
      final api = FakeApi();
      await tester.pumpWidget(app(api, '/blocks/b1/edit'));
      await tester.pumpAndSettle();
      api.b1Deleted = true;
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Block not found'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);
      await tester.binding.handlePopRoute(); // back
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
    });

    testWidgets('deleted since: says so', (tester) async {
      final api = FakeApi()..b3Deleted = true;
      await saveStale(tester, api);
      expect(find.text('Block not found'), findsOneWidget);
      expect(api.saved, isEmpty);
      // Nothing left to save or delete.
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      expect(find.byTooltip('More'), findsNothing);
      await tester.binding.handlePopRoute(); // back
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
    });
  });

  testWidgets('another 409 keeps the changes and says why', (tester) async {
    final api = FakeApi()..b1Clash = true;
    await tester.pumpWidget(app(api, '/blocks/b1/edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Not saved'), findsNothing); // no "replaced" dialog
    expect(find.text('Some other conflict'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget); // still there
  });

  testWidgets('a nameless block is not sent', (tester) async {
    final api = FakeApi();
    await tester.pumpWidget(app(api, '/blocks/new'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Give the block a name'), findsOneWidget);
    expect(api.saved, isEmpty);
  });

  group('delete', () {
    Future<void> chooseDelete(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    }

    testWidgets('a block in no workout, after asking', (tester) async {
      final api = FakeApi();
      await tester.pumpWidget(app(api, '/blocks/b2/edit'));
      await tester.pumpAndSettle();
      await chooseDelete(tester);
      expect(find.text('Delete Spare stretches?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(api.deleted, ['/blocks/b2']);
      expect(find.text('Workouts'), findsOneWidget); // back to the list
    });

    testWidgets('a block in a workout says where, and stays', (tester) async {
      final api = FakeApi();
      await tester.pumpWidget(app(api, '/blocks/b1/edit'));
      await tester.pumpAndSettle();
      await chooseDelete(tester);
      expect(find.text('Core strength is in use'), findsOneWidget);
      expect(
        find.text(
          "It's in Morning PT, Lower back PT. Take it out of those workouts "
          'first, then you can delete it.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(api.deleted, isEmpty);
      expect(find.text('Edit block'), findsOneWidget);
    });

    testWidgets('a new block has nothing to delete', (tester) async {
      await tester.pumpWidget(app(FakeApi(), '/blocks/new'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More'), findsNothing);
    });
  });
}
