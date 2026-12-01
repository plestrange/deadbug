import 'package:deadbug/activities/activity.dart';
import 'package:deadbug/cardio/cardio.dart';
import 'package:deadbug/cardio/cardio_screen.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ActivitySummary act(String id, String sport, DateTime start, double m, int s) =>
    ActivitySummary(
      id: id,
      sport: sport,
      startedAt: start,
      endedAt: start.add(Duration(seconds: s)),
      durationS: s,
      distanceM: m,
    );

const mile = 1609.344;

void main() {
  // A Saturday; weeks start on Sunday (en_US).
  final today = DateTime(2026, 11, 14);

  group('cardioWeeks', () {
    test('12 weeks at least, oldest first, ending this week', () {
      final weeks = cardioWeeks(
        [act('r', 'running', DateTime(2026, 11, 10, 7), mile, 600)],
        today: today,
        firstDayOfWeek: 0,
      );
      expect(weeks, hasLength(12));
      expect(weeks.last.start, DateTime(2026, 11, 8));
      expect(weeks.first.start, DateTime(2026, 8, 23));
      expect(weeks.last.meters('running'), mile);
      // Empty weeks stay in.
      expect(weeks.first.activities, isEmpty);
    });

    test('goes back to your first run, and leaves walks out', () {
      final weeks = cardioWeeks(
        [
          act('old', 'cycling', DateTime(2026, 3, 4, 7), 20000, 3600),
          act('w', 'walking', DateTime(2026, 11, 10, 7), 3000, 1800),
          act('r1', 'running', DateTime(2026, 11, 9, 7), mile, 600),
          act('r2', 'running', DateTime(2026, 11, 12, 7), 2 * mile, 1300),
        ],
        today: today,
        firstDayOfWeek: 0,
      );
      expect(weeks.first.start, DateTime(2026, 3, 1));
      expect(weeks.first.seconds('cycling'), 3600);
      final now = weeks.last;
      expect(now.activities.map((a) => a.id), ['r2', 'r1']); // newest first
      expect(now.total('running', CardioMeasure.distance), 3 * mile);
      expect(now.total('running', CardioMeasure.time), 1900);
    });

    test('total time', () {
      expect(formatTotalTime(0), '–');
      expect(formatTotalTime(47 * 60), '47 min');
      expect(formatTotalTime(65 * 60), '1h 05m');
    });
  });

  group('Run totals in History', () {
    Future<void> pump(
      WidgetTester tester,
      List<ActivitySummary> activities,
    ) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            distanceUnitProvider.overrideWith((ref) => 'mi'),
            historyProvider.overrideWith(
              (ref) => History(const [], activities: activities),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: CardioTotals(today: today)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final activities = [
      act('r1', 'running', DateTime(2026, 11, 10, 7), 3 * mile, 1800),
      act('b1', 'cycling', DateTime(2026, 11, 12, 7), 15 * mile, 3600),
      act('r0', 'running', DateTime(2026, 11, 3, 7), 2 * mile, 1200),
    ];

    testWidgets('weeks listed newest first with each sport', (tester) async {
      await pump(tester, activities);
      expect(find.text('Miles per week'), findsOneWidget);
      expect(find.text('This week'), findsOneWidget);
      expect(find.text('3.00 mi'), findsOneWidget);
      expect(find.text(' · 1 run'), findsNWidgets(2));
      expect(find.text('15.0 mi'), findsOneWidget);
      expect(find.text(' · 1 ride'), findsOneWidget);
      expect(find.text('Last week'), findsOneWidget);
      expect(find.text('2.00 mi'), findsOneWidget);
      // Quiet weeks say so, without judging.
      expect(find.text('No runs or rides'), findsWidgets);
    });

    testWidgets('time, and one sport at a time', (tester) async {
      await pump(tester, activities);
      await tester.tap(find.text('Time'));
      await tester.pumpAndSettle();
      expect(find.text('Hours per week'), findsOneWidget);
      expect(find.text('30 min'), findsOneWidget);
      expect(find.text('1h 00m'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<String>),
          matching: find.text('Riding'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Riding · hours per week'), findsOneWidget);
      expect(find.text('30 min'), findsNothing);
      expect(find.text('No rides'), findsWidgets);
    });

    testWidgets('a week opens to its runs and rides', (tester) async {
      await pump(tester, activities);
      expect(find.text('Tue · Run'), findsNothing);
      await tester.tap(find.text('This week'));
      await tester.pumpAndSettle();
      expect(find.text('Tue · Run'), findsOneWidget);
      expect(find.text('3.00 mi · 30:00 · 10:00 /mi'), findsOneWidget);
      expect(find.text('Thu · Ride'), findsOneWidget);
      expect(find.text('15.0 mi · 1:00:00 · 15.0 mph'), findsOneWidget);
    });

    testWidgets('nothing yet points to Health Connect', (tester) async {
      await pump(tester, const []);
      expect(
        find.textContaining('connect it from the account'),
        findsOneWidget,
      );
    });
  });
}
