/// Running plans as edited: weeks of runs and rides, laid out one by one.
///
/// The API stores each plan's items with the days they apply (see [RunPlan]);
/// here a plan is a plain grid of weeks × days, and saving sends the whole
/// grid to apply from today. Days before today can't change.
library;

import '../history/history.dart' show dayOf;
import 'plan.dart';

/// One week: seven days (Monday first), each with its runs and rides.
typedef RunWeek = List<List<Planned>>;

RunWeek emptyWeek() => [for (var d = 0; d < 7; d++) <Planned>[]];

RunWeek copyWeek(RunWeek week) => [
  for (final day in week) [...day],
];

/// The Monday on or after [day].
DateTime mondayOnOrAfter(DateTime day) {
  day = dayOf(day);
  return addDays(day, (8 - day.weekday) % 7);
}

/// The Monday of [day]'s week.
DateTime mondayOf(DateTime day) => addDays(dayOf(day), 1 - day.weekday);

/// A running plan being edited.
class RunPlanDraft {
  RunPlanDraft({
    required this.id,
    required this.name,
    required this.startsOn,
    required this.weeks,
    required this.today,
    this.isNew = true,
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

  /// A Monday. Only a plan that hasn't started can move.
  DateTime startsOn;
  final List<RunWeek> weeks;
  final DateTime today;

  /// Not saved yet.
  final bool isNew;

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

  /// The API's body, applying from today.
  Map<String, dynamic> toJson() => {
    'starting': formatDate(today),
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

/// Where a new plan starts: next Monday (or today, if it's Monday), and
/// after any plan that's on or coming up.
DateTime nextPlanStart(Schedule schedule, DateTime today) {
  var start = mondayOnOrAfter(today);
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
