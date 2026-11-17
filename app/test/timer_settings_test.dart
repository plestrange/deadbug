import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/screens/timer_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Map<String, dynamic> me;
  late List<Map<String, dynamic>> patches;
  var online = true;

  Future<void> open(WidgetTester tester) async {
    me = {
      'id': 'dev-user',
      'default_weight_unit': 'lb',
      'default_lead_in_s': 5,
      'default_switch_sides_s': 5,
      'default_rest_after_exercise_s': 30,
      'default_rest_between_rounds_s': 60,
      'default_rest_after_block_s': 90,
    };
    patches = [];
    online = true;
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (!online) throw http.ClientException('offline');
        if (request.method == 'PATCH') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          patches.add(body);
          me = {...me, ...body};
        }
        return http.Response(jsonEncode(me), 200);
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: const MaterialApp(home: TimerSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String from, String to) async {
    await tester.tap(find.text(from));
    await tester.pumpAndSettle();
    await tester.tap(find.text(to).last);
    await tester.pumpAndSettle();
  }

  testWidgets('shows your settings, and saves a change', (tester) async {
    await open(tester);
    expect(find.text('30 s'), findsOneWidget); // between exercises
    expect(find.text('90 s'), findsOneWidget); // between blocks

    await choose(tester, '30 s', '45 s');
    expect(patches, [
      {'default_rest_after_exercise_s': 45},
    ]);
    expect(find.text('45 s'), findsOneWidget);
    expect(find.text('30 s'), findsNothing);
  });

  testWidgets('without signal, it says so and keeps the old value', (
    tester,
  ) async {
    await open(tester);
    online = false;
    await choose(tester, '90 s', '2 min');
    expect(find.textContaining('No signal'), findsOneWidget);
    expect(find.text('90 s'), findsOneWidget);
    expect(patches, isEmpty);
  });

  testWidgets('rest between sets: 2 min 30 s until you change it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester); // an API without the setting yet
    expect(find.text('Rest between sets'), findsOneWidget);
    await choose(tester, '2 min 30 s', '3 min');
    expect(patches, [
      {'default_rest_between_sets_s': 180},
    ]);
    expect(find.text('3 min'), findsOneWidget);
  });
}
