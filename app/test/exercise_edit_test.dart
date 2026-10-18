import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/screens/exercise_edit_screen.dart';
import 'package:deadbug/screens/exercise_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> exercise(String id, {required bool custom}) => {
  'id': id,
  'name': custom ? 'Dumbbell Alternate Bicep Curl' : 'Plank',
  'custom': custom,
  'tracks_reps': true,
  'tracks_duration': false,
  'tracks_weight': true,
  'tracks_distance': false,
  'default_sides': 'each_side',
  'equipment': 'dumbbell',
  'muscles': <String>[],
  'description': null,
  'instructions': null,
  'based_on_exercise_id': null,
  'note': null,
};

void main() {
  final patches = <Map<String, dynamic>>[];

  Widget app(String location) => ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(
        ApiClient(
          baseUrl: 'http://api',
          apiKey: 'key',
          httpClient: MockClient((request) async {
            final id = request.url.pathSegments[1];
            if (request.method == 'PATCH') {
              patches.add(jsonDecode(request.body));
            }
            return http.Response(
              jsonEncode(exercise(id, custom: id == 'mine')),
              200,
            );
          }),
        ),
      ),
    ],
    child: MaterialApp.router(
      routerConfig: GoRouter(
        initialLocation: location,
        routes: [
          GoRoute(
            path: '/exercises/:id',
            builder: (_, s) => ExerciseScreen(id: s.pathParameters['id']!),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, s) =>
                    ExerciseEditScreen(id: s.pathParameters['id']!),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  testWidgets('change your exercise\'s default sides', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app('/exercises/mine'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alternating'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(patches.single['default_sides'], 'alternating');
    expect(patches.single['name'], 'Dumbbell Alternate Bicep Curl');
    expect(find.text('Edit exercise'), findsNothing); // back on the exercise
  });

  testWidgets('built-in exercises offer a copy instead', (tester) async {
    await tester.pumpWidget(app('/exercises/builtin'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit exercise'), findsNothing);
    expect(find.text('Make my own copy'), findsOneWidget);
  });
}
