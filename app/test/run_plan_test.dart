import 'package:deadbug/plan/plan.dart';
import 'package:deadbug/plan/run_plan.dart';
import 'package:flutter_test/flutter_test.dart';

// Monday 7 December 2026: the plan's first day.
final start = DateTime(2026, 12, 7);

const run30 = Planned.cardio(PlanKind.running, targetDurationS: 1800);
const run5k = Planned.cardio(PlanKind.running, targetDistanceM: 5000);
const ride45 = Planned.cardio(PlanKind.cycling, targetDurationS: 2700);
const legs = Planned.workout(
  PlannedWorkout(id: 'legs', name: 'PT + Legs', versionIds: ['legs']),
);

RunItem item(
  String id,
  int week,
  int weekday,
  Planned planned, {
  int position = 0,
  DateTime? from,
  DateTime? until,
}) => RunItem(
  id: id,
  week: week,
  weekday: weekday,
  position: position,
  planned: planned,
  activeFrom: from ?? DateTime(2026, 12, 1),
  activeUntil: until,
);

/// Four weeks: week 1 Tue + Sat, week 2 Mon + Thu (a run and a ride).
RunPlan basePlan({List<RunItem>? items, int weeks = 4}) => RunPlan(
  id: 'base',
  name: 'Base build',
  startsOn: start,
  weeks: weeks,
  items:
      items ??
      [
        item('w1-tue', 0, 1, run30),
        item('w1-sat', 0, 5, run5k),
        item('w2-mon', 1, 0, run30),
        item('w2-thu-run', 1, 3, run30),
        item('w2-thu-ride', 1, 3, ride45, position: 1),
      ],
);

/// Legs on Mondays and a run on Wednesdays in the weekly plan.
final slots = [
  Slot(
    id: 's-legs',
    weekday: 0,
    position: 0,
    planned: legs,
    activeFrom: DateTime(2026, 11, 1),
  ),
  Slot(
    id: 's-run',
    weekday: 2,
    position: 0,
    planned: run5k,
    activeFrom: DateTime(2026, 11, 1),
  ),
];

Schedule withPlans(List<RunPlan> plans) =>
    Schedule(slots: slots, days: const {}, runPlans: plans);

void main() {
  group('filling days from a running plan', () {
    final s = withPlans([basePlan()]);

    test('each week has its own days', () {
      expect(s.itemsOn(addDays(start, 1)).map((i) => i.runItemId), ['w1-tue']);
      expect(s.itemsOn(addDays(start, 8)), isEmpty); // Tue of week 2
      expect(s.itemsOn(addDays(start, 10)).map((i) => i.runItemId), [
        'w2-thu-run',
        'w2-thu-ride',
      ]);
    });

    test('workouts still come from the weekly plan, runs from the plan', () {
      final mon2 = addDays(start, 7);
      expect(s.itemsOn(mon2).map((i) => i.slotId ?? i.runItemId), [
        's-legs',
        'w2-mon',
      ]);
      // The weekly plan's Wednesday run is off.
      expect(s.itemsOn(addDays(start, 2)), isEmpty);
    });

    test('before the first plan, the weekly plan\'s runs are on', () {
      final wedBefore = addDays(start, -5);
      expect(s.itemsOn(wedBefore).map((i) => i.slotId), ['s-run']);
    });

    test('after it ends, no runs at all', () {
      final wedAfter = addDays(start, 30);
      expect(basePlan().covers(wedAfter), isFalse);
      expect(s.itemsOn(wedAfter), isEmpty);
    });

    test('a day changed by hand keeps its own items', () {
      final tue = addDays(start, 1);
      final changed = Schedule(
        slots: slots,
        runPlans: [basePlan()],
        days: {tue: const []},
      );
      expect(changed.itemsOn(tue), isEmpty);
    });

    test('earlier days keep the version in force then', () {
      final edited = basePlan(
        items: [
          item('old', 0, 1, run30, until: DateTime(2026, 12, 9)),
          item('new', 0, 1, run5k, from: DateTime(2026, 12, 9)),
          item('new-thu', 0, 3, run5k, from: DateTime(2026, 12, 9)),
        ],
      );
      final s = withPlans([edited]);
      expect(s.itemsOn(addDays(start, 1)).single.runItemId, 'old');
      expect(s.itemsOn(addDays(start, 3)).single.runItemId, 'new-thu');
    });

    test('a plan item taken off a day is skipped, not lost', () {
      final tue = addDays(start, 1);
      final changes = removeItem(s, tue, 0);
      expect(changes[tue]!.single.skipped, isTrue);
      expect(changes[tue]!.single.runItemId, 'w1-tue');
    });

    test('reads back the same from the phone\'s copy', () {
      final again = Schedule.fromJson(s.toJson());
      expect(again.runPlans.single.items.length, 5);
      expect(
        again.itemsOn(addDays(start, 10)).map((i) => i.planned.label('km')),
        ['Run · 30 min', 'Ride · 45 min'],
      );
    });
  });

  group('editing', () {
    test('a past plan copies as it was done', () {
      final today = DateTime(2027, 2, 1);
      final draft = RunPlanDraft.copy(
        basePlan(),
        'next',
        startsOn: nextPlanStart(withPlans([basePlan()]), today),
        today: today,
      );
      expect(draft.startsOn, today);
      expect(draft.weeks.length, 4);
      expect(draft.weeks[1][3], [run30, ride45]);
      expect(draft.locked(0, 0), isFalse);
    });

    test('days before today are locked', () {
      final today = addDays(start, 9); // Wed of week 2
      final draft = RunPlanDraft.edit(basePlan(), today: today);
      expect(draft.currentWeek, 1);
      expect(draft.locked(1, 1), isTrue);
      expect(draft.locked(1, 2), isFalse);
      expect(draft.weekPast(0), isTrue);
      expect(draft.weekStarted(1), isTrue);
      expect(draft.weekStarted(2), isFalse);
    });

    test('copy last week adds the same week at the end', () {
      final draft = RunPlanDraft.edit(basePlan(weeks: 2), today: start);
      draft.addWeek();
      expect(draft.weeks.length, 3);
      expect(draft.weeks[2], draft.weeks[1]);
      // A copy, not the same lists.
      draft.weeks[2][0].clear();
      expect(draft.weeks[1][0], [run30]);
    });

    test('inserting a week pushes the rest back', () {
      final today = addDays(start, 9); // Wed of week 2
      final draft = RunPlanDraft.edit(basePlan(), today: today);
      draft.insertWeek(1, copyPrevious: true);
      expect(draft.weeks.length, 5);
      // Week 2 repeats week 1 from today on; Mon and Tue already happened.
      expect(draft.weeks[1][0], [run30]); // Mon: as it was
      expect(draft.weeks[1][5], [run5k]); // Sat: week 1's
      expect(draft.weeks[1][3], isEmpty); // Thu: week 1 had nothing
      // The old week 2 is week 3 now.
      expect(draft.weeks[2][3], [run30, ride45]);

      final empty = RunPlanDraft.edit(basePlan(), today: today)
        ..insertWeek(1, copyPrevious: false);
      expect(empty.weeks[1][5], isEmpty);
    });

    test('the API body lists every day\'s items', () {
      final draft = RunPlanDraft.edit(basePlan(weeks: 2), today: start);
      final body = draft.toJson();
      expect(body['starting'], '2026-12-07');
      expect(body['starts_on'], '2026-12-07');
      expect(body['weeks'], 2);
      expect(body['items'], hasLength(5));
      expect((body['items'] as List).last, {
        'week': 1,
        'weekday': 3,
        'kind': 'cycling',
        'target_distance_m': null,
        'target_duration_s': 2700,
      });
    });

    test('a new plan starts next Monday, after any plan on or coming up', () {
      final thu = DateTime(2026, 12, 3);
      expect(nextPlanStart(Schedule.empty, thu), start);
      expect(nextPlanStart(Schedule.empty, start), start);
      expect(nextPlanStart(withPlans([basePlan()]), thu), DateTime(2027, 1, 4));
    });
  });

  group('notice on Plan', () {
    test('nothing before the last week', () {
      expect(runPlanNotice(withPlans([basePlan()]), addDays(start, 15)), null);
      expect(runPlanNotice(withPlans([]), start), null);
    });

    test('in the last week, it\'s ending', () {
      final notice = runPlanNotice(withPlans([basePlan()]), addDays(start, 21));
      expect(notice, isA<PlanEnding>());
    });

    test('not if the next plan is set up', () {
      final next = RunPlan(
        id: 'next',
        name: 'Next',
        startsOn: DateTime(2027, 1, 4),
        weeks: 2,
        items: const [],
      );
      final s = withPlans([basePlan(), next]);
      expect(runPlanNotice(s, addDays(start, 21)), null);
      // Nor once the next one's on.
      expect(runPlanNotice(s, DateTime(2027, 1, 4)), null);
    });

    test('after it ends, no running plan', () {
      final notice = runPlanNotice(
        withPlans([basePlan()]),
        DateTime(2027, 1, 4),
      );
      expect(notice, isA<PlanEnded>());
      expect(notice!.plan.id, 'base');
    });
  });
}
