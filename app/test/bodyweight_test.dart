import 'package:deadbug/editor/draft.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/models/resistance.dart';
import 'package:deadbug/progress/exercise_progress_screen.dart';
import 'package:deadbug/progress/progress.dart';
import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/number_row.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/weights/bodyweight.dart';
import 'package:deadbug/weights/weights.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'flow_test.dart' as flow;

Map<String, dynamic> pullUp({double? target, Map<String, dynamic>? last}) => {
  ...flow.exercise(
    'Pull-up',
    weight: true,
    targetReps: 5,
    targetWeight: target,
    targetWeightUnit: target == null ? null : 'lb',
    last: last,
  ),
  'resistance': loadedBodyweight,
  'resistances': ['band', loadedBodyweight],
  'lasts': {loadedBodyweight: ?last},
};

void main() {
  test('how the weight reads', () {
    expect(formatLift(loadedBodyweight, 25, 'lb'), 'BW + 25 lb');
    expect(formatLift(loadedBodyweight, -40, 'lb'), 'BW − 40 lb');
    expect(formatLift(loadedBodyweight, 0, 'lb'), 'BW');
    expect(formatLift('dumbbell', 25, 'lb'), '25 lb');
    SetLog set(double? weight) => SetLog(
      id: 's',
      round: 1,
      reps: 5,
      weight: weight,
      weightUnit: weight == null ? null : 'lb',
      resistance: loadedBodyweight,
      completedAt: DateTime(2026),
    );
    expect(describeSet(set(-40)), '5 reps BW − 40 lb');
    expect(describeSet(set(0)), '5 reps BW');
    expect(describeSet(set(null)), '5 reps BW'); // from before the scale
  });

  test('a workout starts at the target, last time, or bodyweight', () {
    double? start(Map<String, dynamic> exercise) {
      final s = flow.session([
        flow.block('Back', 'circuit', 3, [exercise]),
      ]);
      return s.prefill(s.steps.first).weight;
    }

    final assisted = {'reps': 5, 'weight': -40, 'weight_unit': 'lb'};
    expect(start(pullUp(target: 10, last: assisted)), 10);
    expect(start(pullUp(last: assisted)), -40);
    expect(start(pullUp(last: {'reps': 5})), 0);
    expect(start(pullUp()), 0);
  });

  testWidgets('the buttons run from assisted through bodyweight to added', (
    tester,
  ) async {
    double? value = -5;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NumberCard(
              label: 'Weight',
              value: value,
              step: 5,
              smallStep: 1,
              lowest: null,
              stepFormat: plainNumber,
              format: (v) => formatLift(loadedBodyweight, v, '').trim(),
              onChanged: (v) => setState(() => value = v),
              onType: () => typeBodyweight(
                context,
                value: value ?? 0,
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('BW − 5'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget); // not "+BW + 5"
    for (final shown in ['BW', 'BW + 5']) {
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      expect(find.text(shown), findsOneWidget);
    }
    for (final shown in ['BW', 'BW − 5', 'BW − 10']) {
      await tester.tap(find.byTooltip('Less'));
      await tester.pump();
      expect(find.text(shown), findsOneWidget);
    }

    await tester.tap(find.text('BW − 10'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '42.5');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(value, -42.5); // still assisted
    await tester.tap(find.text('BW − 42.5'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Added'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(value, 42.5);
  });

  ExerciseProgress progress(List<double> values) => ExerciseProgress.fromJson({
    'exercise_id': 'pull-up',
    'name': 'Pull-up',
    'measure': 'weight',
    'weight_unit': 'lb',
    'resistance': loadedBodyweight,
    'points': [
      for (final (i, v) in values.indexed)
        {
          'session_id': 's$i',
          'started_at': DateTime.utc(2026, 10, 1 + 7 * i).toIso8601String(),
          'value': v,
        },
    ],
  });

  test('less help is progress', () {
    final p = progress([-40, -25]);
    expect(p.trend, Trend.up);
    expect(p.format(p.best), 'BW − 25 lb');
  });

  for (final values in [
    <double>[-40, -10, 0, 15],
    <double>[-40, -30],
    <double>[0],
    <double>[5, 10],
  ]) {
    testWidgets('the chart draws $values', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 220,
              child: ProgressChart([progress(values)]),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('BW'), findsOneWidget);
    });
  }
}
