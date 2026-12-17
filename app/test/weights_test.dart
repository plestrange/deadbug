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

  group('changing as few plates as possible', () {
    (String?, String?) next(List<double> lifted, double weight) {
      final on = loadedAfter(lifted, 45, gym.plates);
      final load = reloadFor(weight, 45, gym.plates, on);
      return (
        load?.sideLabel,
        load == null ? null : plateChange(on, load.side),
      );
    }

    test('going up, add to what is on', () {
      expect(next([135], 155), ('45 + 10', 'Add 10 each side'));
      expect(next([135, 155], 185), ('45 + 10 + 15', 'Add 15 each side'));
      // The order it was built in carries on.
      expect(next([135, 155, 185], 190), (
        '45 + 10 + 15 + 2.5',
        'Add 2.5 each side',
      ));
    });

    test('going down, plates come off from the outside', () {
      expect(next([135, 155, 185], 155), ('45 + 10', 'Take off 15 each side'));
      expect(next([185], 155), ('45 + 10', 'Take off 25, add 10 each side'));
      expect(next([185], 45), ('', 'Take off 25 + 45 each side'));
    });

    test('the same weight, or from an empty bar', () {
      expect(next([185, 185], 185), ('45 + 25', null));
      expect(next([45], 135), ('45', 'Add 45 each side'));
      expect(next([185], 40), (null, null)); // lighter than the bar
    });

    test('always makes the weight, whatever was on', () {
      for (var from = 45.0; from <= 315; from += 7) {
        for (var to = 45.0; to <= 315; to += 9) {
          final on = loadedAfter([from], 45, gym.plates);
          final load = reloadFor(to, 45, gym.plates, on)!;
          expect(load.side.fold(45.0, (a, b) => a + 2 * b), to);
        }
      }
    });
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
    WeightSettings saved() =>
        WeightSettings.fromJson(me['weight_settings'] as Map<String, dynamic>);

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
