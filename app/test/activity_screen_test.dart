import 'dart:convert';

import 'package:deadbug/activities/activity_screen.dart';
import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'exercise_edit_test.dart' show FakeLauncher;

Map<String, dynamic> run({String? feeling, String? notes}) => {
  'id': 'a1',
  'sport': 'running',
  'started_at': '2026-11-11T17:19:41Z',
  'ended_at': '2026-11-11T17:26:06Z',
  'utc_offset_s': -28800,
  'duration_s': 385,
  'distance_m': 970.4,
  'distance_estimated': true,
  'heart_rate_avg': 163,
  'feeling': feeling,
  'source_app': 'com.garmin.android.apps.connectmobile',
  'external_id': '25045740476',
  'elevation_gain_m': 8.0,
  'calories_kcal': 78,
  'heart_rate_max': 174,
  'heart_rate': [
    [0, 120],
    [60, 150],
    [180, 165],
    [385, 172],
  ],
  'notes': notes,
  'hidden': false,
};

void main() {
  late List<Map<String, dynamic>> patches;
  late FakeLauncher launcher;
  late Map<String, dynamic> served;

  setUp(() {
    patches = [];
    served = run();
    launcher = FakeLauncher();
    UrlLauncherPlatform.instance = launcher;
  });

  Future<void> pump(WidgetTester tester, {String unit = 'mi'}) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/history/activities/a1',
      routes: [
        GoRoute(
          path: '/history',
          builder: (context, state) => const Scaffold(body: Text('History')),
          routes: [
            GoRoute(
              path: 'activities/:id',
              builder: (context, state) =>
                  ActivityScreen(id: state.pathParameters['id']!),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          distanceUnitProvider.overrideWith((ref) => unit),
          historyProvider.overrideWith((ref) => History([])),
          apiClientProvider.overrideWithValue(
            ApiClient(
              baseUrl: 'http://api',
              apiKey: 'key',
              httpClient: MockClient((request) async {
                if (request.method == 'PATCH') {
                  patches.add(jsonDecode(request.body) as Map<String, dynamic>);
                  if (patches.last['distance_m'] case final num m) {
                    served = {
                      ...served,
                      'distance_m': m,
                      'distance_estimated': false,
                      'distance_entered': true,
                    };
                  }
                }
                return http.Response(jsonEncode(served), 200);
              }),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a run\'s numbers, in your units', (tester) async {
    await pump(tester);
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('0.60 mi'), findsOneWidget);
    expect(find.text('6:25'), findsOneWidget);
    expect(find.text('10:38'), findsOneWidget);
    expect(find.textContaining('worked out from your speed'), findsOneWidget);
    expect(find.text('163'), findsOneWidget);
    expect(find.text('174'), findsOneWidget);
    expect(find.text('26 ft'), findsOneWidget);
    expect(find.text('78'), findsOneWidget);
  });

  testWidgets('kilometres and metres', (tester) async {
    await pump(tester, unit: 'km');
    expect(find.text('0.97 km'), findsOneWidget);
    expect(find.text('6:37'), findsOneWidget);
    expect(find.text('8 m'), findsOneWidget);
  });

  testWidgets('how it felt saves as you go', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Tough'));
    await tester.pumpAndSettle();
    expect(patches.last, {'feeling': 'tough'});

    await tester.enterText(find.byType(TextField), 'Windy ');
    await tester.pump(const Duration(seconds: 2));
    expect(patches.last, {'notes': 'Windy'});

    await tester.tap(find.text('Tough')); // again: clears it
    await tester.pumpAndSettle();
    expect(patches.last, {'feeling': null});
  });

  testWidgets('open it in Garmin Connect', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Open in Garmin Connect'));
    await tester.pumpAndSettle();
    expect(launcher.opened, [
      'https://connect.garmin.com/modern/activity/25045740476',
    ]);
  });

  testWidgets('hide it, after asking', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.text('Hide this run?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Hide'));
    await tester.pumpAndSettle();
    expect(patches.last, {'hidden': true});
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Hid the run'), findsOneWidget);
  });

  testWidgets('type in the distance Garmin shows', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Edit'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).controller!.text, '0.60');
    await tester.enterText(field, '1.16');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(patches.last['distance_m'], closeTo(1866.84, 0.01));
    expect(find.text('1.16 mi'), findsOneWidget);
    expect(find.text('Distance entered by you.'), findsOneWidget);
  });

  testWidgets('a measured distance has nothing to edit', (tester) async {
    served = {...run(), 'distance_estimated': false};
    await pump(tester);
    expect(find.widgetWithText(TextButton, 'Edit'), findsNothing);
  });
}
