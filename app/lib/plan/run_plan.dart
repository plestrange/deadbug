/// Running plans as edited: weeks of runs and rides, laid out one by one.
///
/// The API stores each plan's items with the days they apply (see [RunPlan]);
/// here a plan is a plain grid of weeks × days, and saving sends the whole
/// grid to apply from today. Days before today can't change.
library;

import '../activities/activity.dart' show metersTo;
import '../history/history.dart' show dayOf;
import 'plan.dart';

/// One week: seven days (Sunday first), each with its runs and rides.
typedef RunWeek = List<List<Planned>>;

RunWeek emptyWeek() => [for (var d = 0; d < 7; d++) <Planned>[]];

RunWeek copyWeek(RunWeek week) => [
  for (final day in week) [...day],
];

/// The Sunday on or after [day]. Running plans' weeks run Sunday to
/// Saturday.
DateTime sundayOnOrAfter(DateTime day) {
  day = dayOf(day);
  return addDays(day, (7 - day.weekday % 7) % 7);
}

/// A running plan being edited.
class RunPlanDraft {
  RunPlanDraft({
    required this.id,
    required this.name,
    required this.startsOn,
    required this.weeks,
    required this.today,
    this.isNew = true,
    this.base,
  });

  /// A new plan with one empty week.
  factory RunPlanDraft.blank(
    String id, {
    required DateTime startsOn,
    required DateTime today,
  }) => RunPlanDraft(
    id: id,
    name: 'Running plan',
    startsOn: startsOn,
    weeks: [emptyWeek()],
    today: dayOf(today),
  );

  /// [plan] as it stands: past days as they were planned, the rest as
  /// they're planned now.
  factory RunPlanDraft.edit(RunPlan plan, {required DateTime today}) =>
      RunPlanDraft(
        id: plan.id,
        name: plan.name,
        startsOn: plan.startsOn,
        weeks: _weeksOf(plan, dayOf(today)),
        today: dayOf(today),
        isNew: false,
        base: plan.version,
      );

  /// A new plan with [plan]'s weeks, starting on [startsOn].
  factory RunPlanDraft.copy(
    RunPlan plan,
    String id, {
    required DateTime startsOn,
    required DateTime today,
  }) => RunPlanDraft(
    id: id,
    name: plan.name,
    startsOn: startsOn,
    weeks: _weeksOf(plan, dayOf(today)),
    today: dayOf(today),
  );

  static List<RunWeek> _weeksOf(RunPlan plan, DateTime today) => [
    for (var w = 0; w < plan.weeks; w++)
      [
        for (var d = 0; d < 7; d++)
          () {
            final date = addDays(plan.weekStart(w), d);
            final asOf = date.isBefore(today) ? date : today;
            return [
              for (final i
                  in plan.items
                      .where(
                        (i) =>
                            i.week == w && i.weekday == d && i.activeOn(asOf),
                      )
                      .toList()
                    ..sort((a, b) => a.position.compareTo(b.position)))
                i.planned,
            ];
          }(),
      ],
  ];

  final String id;
  String name;

  /// A Sunday. Only a plan that hasn't started can move.
  DateTime startsOn;
  final List<RunWeek> weeks;
  final DateTime today;

  /// Not saved yet.
  final bool isNew;

  /// The version this was opened from, if it's a saved plan.
  final String? base;

  DateTime weekStart(int week) => addDays(startsOn, 7 * week);
  DateTime dateOf(int week, int weekday) => addDays(weekStart(week), weekday);

  /// The day after its last day.
  DateTime get endsOn => weekStart(weeks.length);

  bool get started => !today.isBefore(startsOn);

  /// Before today: what was planned then stays.
  bool locked(int week, int weekday) => dateOf(week, weekday).isBefore(today);

  /// Every day of it is before today.
  bool weekPast(int week) => locked(week, 6);

  /// Under way or past, so it can't be taken off.
  bool weekStarted(int week) => !today.isBefore(weekStart(week));

  /// The week today is in, or null outside the plan.
  int? get currentWeek {
    final n = daysBetween(startsOn, today);
    if (n < 0) return null;
    final w = (n / 7).floor();
    return w < weeks.length ? w : null;
  }

  /// "Copy last week": a new week at the end, the same as the one before.
  void addWeek({bool copyLast = true}) => weeks.add(
    copyLast && weeks.isNotEmpty ? copyWeek(weeks.last) : emptyWeek(),
  );

  /// Push week [at] and every week after it back by one, leaving a week
  /// in its place: empty, or a copy of the week before. Days already past
  /// keep what they had.
  void insertWeek(int at, {required bool copyPrevious}) {
    final source = copyPrevious && at > 0 ? weeks[at - 1] : emptyWeek();
    final inserted = [
      for (var d = 0; d < 7; d++)
        at < weeks.length && locked(at, d) ? [...weeks[at][d]] : [...source[d]],
    ];
    weeks.insert(at, inserted);
  }

  /// Take week [at] off; later weeks move up. Only weeks still to come.
  void removeWeek(int at) {
    assert(!weekStarted(at));
    weeks.removeAt(at);
  }

  /// The API's body, applying from [starting]: the day it's saved, which
  /// can be later than [today] if the editor stayed open past midnight.
  Map<String, dynamic> toJson({required DateTime starting}) => {
    'starting': formatDate(dayOf(starting)),
    'base': ?base,
    'name': name.trim(),
    'starts_on': formatDate(startsOn),
    'weeks': weeks.length,
    'items': [
      for (final (w, week) in weeks.indexed)
        for (final (d, day) in week.indexed)
          for (final p in day)
            {
              'week': w,
              'weekday': d,
              'kind': p.kind.name,
              'target_distance_m': p.targetDistanceM,
              'target_duration_s': p.targetDurationS,
            },
    ],
  };
}

/// Where a new plan starts: next Sunday (or today, if it's Sunday), and
/// after any plan that's on or coming up.
DateTime nextPlanStart(Schedule schedule, DateTime today) {
  var start = sundayOnOrAfter(today);
  for (final p in schedule.runPlans) {
    if (p.endsOn.isAfter(start)) start = p.endsOn;
  }
  return start;
}

// The notice at the top of Plan

sealed class RunPlanNotice {
  const RunPlanNotice(this.plan);
  final RunPlan plan;
}

/// In [plan]'s last week, with nothing after it.
class PlanEnding extends RunPlanNotice {
  const PlanEnding(super.plan);
}

/// [plan] has ended and nothing's on or coming up.
class PlanEnded extends RunPlanNotice {
  const PlanEnded(super.plan);
}

/// What to say about running plans at the top of Plan, if anything.
RunPlanNotice? runPlanNotice(Schedule schedule, DateTime today) {
  today = dayOf(today);
  final plans = schedule.runPlans;
  if (plans.isEmpty) return null;
  if (schedule.runPlanOn(today) case final current?) {
    final lastWeek = current.weekStart(current.weeks - 1);
    final next = plans.any((p) => !p.startsOn.isBefore(current.endsOn));
    return !today.isBefore(lastWeek) && !next ? PlanEnding(current) : null;
  }
  if (plans.any((p) => p.startsOn.isAfter(today))) return null;
  return PlanEnded(plans.last);
}

// Totals and ticks

/// e.g. "3.5", "12": a distance in [unit], to at most one decimal.
String shortDistance(double meters, String unit) {
  final n = metersTo(meters, unit);
  final tenths = (n * 10).round();
  return tenths % 10 == 0
      ? '${tenths ~/ 10}'
      : (tenths / 10).toStringAsFixed(1);
}

/// What a week plans in all, e.g. ["8.5 mi"], or ["8.5 mi", "ride 20 mi"].
/// Runs by distance come first; runs set by time and rides are their own
/// figures, never added in. Empty for a week with nothing planned.
List<String> weekTotals(RunWeek week, String unit) {
  double runM = 0, rideM = 0;
  int runS = 0, rideS = 0;
  for (final day in week) {
    for (final p in day) {
      final ride = p.kind == PlanKind.cycling;
      if (p.kind != PlanKind.running && !ride) continue;
      if (p.targetDistanceM case final m?) {
        ride ? rideM += m : runM += m;
      } else if (p.targetDurationS case final s?) {
        ride ? rideS += s : runS += s;
      }
    }
  }
  return [
    if (runM > 0) '${shortDistance(runM, unit)} $unit',
    if (runS > 0) '${runM > 0 ? 'run ' : ''}${formatMinutes(runS)}',
    if (rideM > 0) 'ride ${shortDistance(rideM, unit)} $unit',
    if (rideS > 0) 'ride ${formatMinutes(rideS)}',
  ];
}

/// Which of a day's planned runs and rides are done (their indexes in
/// [items]), counted as the Plan tab does: by sport, in order.
Set<int> doneOnDay(List<Planned> items, PlanDay day) {
  final done = <PlanKind, int>{};
  for (final e in day.entries) {
    if (!e.item.planned.isWorkout && e.state == ItemState.done) {
      done.update(e.item.planned.kind, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final ticked = <int>{};
  for (var i = 0; i < items.length; i++) {
    final kind = items[i].kind;
    if (items[i].isWorkout || (done[kind] ?? 0) == 0) continue;
    done[kind] = done[kind]! - 1;
    ticked.add(i);
  }
  return ticked;
}
