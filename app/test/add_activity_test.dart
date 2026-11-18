import 'dart:convert';

import 'package:deadbug/activities/activity_screen.dart';
import 'package:deadbug/activities/add_activity_screen.dart';
import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'activity_screen_test.dart' show run;

void main() {
  test('times as you type them', () {
    expect(parseDuration('32:10'), 32 * 60 + 10);
    expect(parseDuration('1:02:03'), 3723);
    expect(parseDuration('45'), 45 * 60);
    expect(parseDuration(' 5:07 '), 307);
    expect(parseDuration('5:75'), isNull);
    expect(parseDuration('1:75:00'), isNull);
    expect(parseDuration('1::2'), isNull);
    expect(parseDuration(''), isNull);
  });

  late List<http.Request> requests;
  late Map<String, dynamic> stored;

  Future<void> pump(WidgetTester tester, String location) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    requests = [];
    final router = GoRouter(
      initialLocation: '/cardio',
      routes: [
        GoRoute(
          path: '/history',
          builder: (context, state) => const Scaffold(body: Text('History')),
          routes: [
            GoRoute(
              path: 'activities/new',
              builder: (context, state) =>
                  AddActivityScreen(now: DateTime(2026, 11, 18, 7, 42)),
            ),
            GoRoute(
              path: 'activities/:id',
              builder: (context, state) => Scaffold(
                body: Text('History page ${state.pathParameters['id']}'),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/cardio',
          builder: (context, state) => const Scaffold(body: Text('Cardio')),
          routes: [
            GoRoute(
              path: 'activities/new',
              builder: (context, state) =>
                  AddActivityScreen(now: DateTime(2026, 11, 18, 7, 42)),
            ),
            GoRoute(
              path: 'activities/:id',
              builder: (context, state) =>
                  ActivityScreen(id: state.pathParameters['id']!),
              routes: [
                GoRoute(
                  path: 'edit',
                  builder: (context, state) =>
                      AddActivityScreen(id: state.pathParameters['id']!),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          distanceUnitProvider.overrideWith((ref) => 'mi'),
          historyProvider.overrideWith((ref) => History([])),
          apiClientProvider.overrideWithValue(
            ApiClient(
              baseUrl: 'http://api',
              apiKey: 'key',
              httpClient: MockClient((request) async {
                requests.add(request);
                if (request.method == 'POST' || request.method == 'PATCH') {
                  final body = jsonDecode(request.body) as Map<String, dynamic>;
                  stored = {
                    ...stored,
                    ...body,
                    if (request.method == 'POST') 'id': 'm1',
                  };
                  return http.Response(jsonEncode(stored), 200);
                }
                if (request.method == 'DELETE') return http.Response('', 204);
                return http.Response(jsonEncode(stored), 200);
              }),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.go(location);
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> byHand() => {
    ...run(),
    'id': 'm1',
    'source_app': 'deadbug',
    'external_id': null,
    'heart_rate': null,
    'heart_rate_max': null,
    'elevation_gain_m': null,
    'calories_kcal': null,
    'distance_estimated': false,
  };

  testWidgets('add a run, then see it', (tester) async {
    stored = byHand();
    await pump(tester, '/cardio/activities/new');
    expect(find.text('Add a run'), findsOneWidget);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('How long it took'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);

    await tester.enterText(find.widgetWithText(TextField, 'Time'), '30:00');
    await tester.enterText(
      find.widgetWithText(TextField, 'Distance (optional)'),
      '3.1',
    );
    await tester.pump();
    expect(find.text('9:41 /mi'), findsOneWidget); // pace as you type

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.method == 'POST');
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(post.url.path, '/activities');
    expect(body['sport'], 'running');
    expect(body['duration_s'], 1800);
    expect((body['distance_m'] as num).round(), 4989); // 3.1 mi
    expect(body['heart_rate_avg'], isNull);
    expect(
      DateTime.parse(body['started_at']).toLocal(),
      DateTime(2026, 11, 18, 7, 40),
    );
    // Its page, where you can say how it felt.
    expect(find.text('How did it feel?'), findsOneWidget);
    expect(find.text('Added by hand.'), findsOneWidget);
  });

  testWidgets('added from History, it opens in History', (tester) async {
    stored = byHand();
    await pump(tester, '/history/activities/new');
    await tester.enterText(find.widgetWithText(TextField, 'Time'), '30:00');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('History page m1'), findsOneWidget);
  });

  testWidgets('a ride shows speed', (tester) async {
    stored = byHand();
    await pump(tester, '/cardio/activities/new');
    await tester.tap(find.text('Ride'));
    await tester.enterText(find.widgetWithText(TextField, 'Time'), '1:00:00');
    await tester.enterText(
      find.widgetWithText(TextField, 'Distance (optional)'),
      '15',
    );
    await tester.pump();
    expect(find.text('Add a ride'), findsOneWidget);
    expect(find.text('15.0 mph'), findsOneWidget);
  });

  testWidgets('edit or delete one added by hand', (tester) async {
    stored = byHand();
    await pump(tester, '/cardio/activities/m1');
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Hide'), findsNothing);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.text('Edit run'), findsOneWidget);
    expect(find.text('6:25'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '6:25'), '7:00');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final patch = requests.singleWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body)['duration_s'], 420);
    expect(find.text('How did it feel?'), findsOneWidget); // back on its page

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'DELETE');
    expect(find.text('Cardio'), findsOneWidget);
  });

  testWidgets('imported runs can only be hidden', (tester) async {
    stored = run();
    await pump(tester, '/cardio/activities/a1');
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Hide'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Added by hand.'), findsNothing);
  });
}
