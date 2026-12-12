import 'package:deadbug/plan/plan.dart';
import 'package:deadbug/plan/run_plan.dart';
import 'package:deadbug/plan/run_plan_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'run_plan_test.dart' show basePlan, start;

void main() {
  // Basic plan: 4 weeks from Sunday 6 Dec 2026; week 1 has a 30 min run on
  // Tue 8 Dec and a 5 km run on Sat 12 Dec.
  final today = DateTime(2026, 12, 10);

  Future<List<(int, int)>> pump(
    WidgetTester tester, {
    Set<int> Function(DateTime, List<Planned>)? done,
  }) async {
    final tapped = <(int, int)>[];
    tester.view
      ..physicalSize = const Size(390, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunPlanCalendar(
            draft: RunPlanDraft.edit(basePlan(), today: today),
            unit: 'km',
            today: today,
            done: done ?? (_, _) => const {},
            onDay: (w, d) => tapped.add((w, d)),
          ),
        ),
      ),
    );
    return tapped;
  }

  testWidgets('a month with its runs and each week\'s total', (tester) async {
    await pump(tester);
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('30m'), findsWidgets);
    // Week 1's total: 5 km, with the timed run beside it.
    expect(find.text('run 30 min'), findsOneWidget);
  });

  testWidgets('tapping a day still to come edits it; past days stay', (
    tester,
  ) async {
    final tapped = await pump(tester);
    await tester.tap(find.text('12')); // Saturday of week 1
    await tester.tap(find.text('8')); // Tuesday, already past
    expect(tapped, [(0, 6)]);
  });

  testWidgets('done runs are ticked', (tester) async {
    await pump(
      tester,
      done: (day, items) => day == addDays(start, 2) ? {0} : const {},
    );
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('moves between the plan\'s months, and no further', (
    tester,
  ) async {
    await pump(tester);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.chevron_left),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Next month'));
    await tester.pump();
    expect(find.text('January 2027'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.chevron_right),
          )
          .onPressed,
      isNull, // the plan ends 2 Jan
    );
  });
}
