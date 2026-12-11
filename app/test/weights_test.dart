import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/weights/weight_settings_screen.dart';
import 'package:deadbug/weights/weights.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const gym = WeightSettings();

  test('the plates for each side', () {
    String? side(double w, [double bar = 45]) =>
        loadFor(w, bar, gym.plates)?.sideLabel;
    expect(side(185), '45 + 25');
    expect(side(185, 35), '45 + 25 + 5');
    expect(side(225), '2 × 45');
    expect(side(46), '0.5');
    expect(side(45), '');
    expect(side(40), null); // lighter than the bar
  });

  test('a weight the plates can\'t make: the nearest below', () {
    final load = loadFor(100, 45, [45, 25, 10])!;
    expect((load.sideLabel, load.total), ('25', 95));
    expect(loadFor(45.5, 45, gym.plates)!.total, 45);
  });

  test('the fewest plates, even where the heaviest first wouldn\'t do', () {
    // 25 first would leave 15, which no plate makes.
    final load = loadFor(125, 45, [25, 20])!;
    expect((load.sideLabel, load.total), ('2 × 20', 125));
  });

  test('dumbbell steps change at the switch', () {
    expect(gym.dumbbellSteps(20), (up: 2.5, down: 2.5));
    expect(gym.dumbbellSteps(25), (up: 5.0, down: 2.5));
    expect(gym.dumbbellSteps(30), (up: 5.0, down: 5.0));
  });

  testWidgets('changing bars, plates and the dumbbell switch', (tester) async {
    Map<String, dynamic> me = {'id': 'dev-user', 'weight_settings': null};
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.method == 'PATCH') {
          me = {...me, ...jsonDecode(request.body) as Map<String, dynamic>};
        }
        return http.Response(jsonEncode(me), 200);
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: const MaterialApp(home: WeightSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    WeightSettings saved() => WeightSettings.fromJson(me['weight_settings']);

    await tester.tap(find.widgetWithText(InputChip, '35 lb'));
    await tester.pumpAndSettle();
    expect(saved().bars, [35, 45]); // now the usual one

    await tester.tap(find.text('Add a plate'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '35');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(saved().plates.take(3), [45, 35, 25]);

    final half = find.widgetWithText(InputChip, '0.5 lb');
    tester.widget<InputChip>(half).onDeleted!();
    await tester.pumpAndSettle();
    expect(saved().plates.last, 1);

    await tester.tap(find.text('25 lb').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 lb').last);
    await tester.pumpAndSettle();
    expect(saved().dumbbellSwitch, 30);
  });
}
