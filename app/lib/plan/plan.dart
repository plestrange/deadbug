/// The Plan tab's data: a weekly template and running plans that fill in
/// upcoming days, days changed by hand, and what's been done against them.
///
/// The API stores the plan (as "schedule"); filling in days, matching what
/// was done and making changes all happen here, as plain functions.
library;

import '../activities/activity.dart';
import '../history/history.dart' show History, SessionSummary, dayOf, weekOf;

/// A workout, run or ride.
enum PlanKind {
  workout,
  running,
  cycling;

  static PlanKind parse(String s) => values.byName(s);
}

/// The workout a slot or item names, as its current version.
class PlannedWorkout {
  const PlannedWorkout({
    required this.id,
    required this.name,
    this.versionIds = const [],
    this.archived = false,
    this.deleted = false,
  });

  factory PlannedWorkout.fromJson(Map<String, dynamic> json) => PlannedWorkout(
    id: json['id'] as String,
    name: json['name'] as String,
    versionIds: (json['version_ids'] as List).cast<String>(),
    archived: (json['archived'] ?? false) as bool,
    deleted: (json['deleted'] ?? false) as bool,
  );

  /// A workout that's since been deleted: shown, and its sessions still
  /// count, but it can't be started or opened.
  factory PlannedWorkout.deleted(String id, List<String> versionIds) =>
      PlannedWorkout(
        id: id,
        name: 'Deleted workout',
        versionIds: versionIds,
        deleted: true,
      );

  /// The current version: the one to start.
  final String id;
  final String name;

  /// Every version, so a session of an older one still counts.
  final List<String> versionIds;
  final bool archived;
  final bool deleted;

  /// Can be started or opened: not deleted. (A copy saved on the phone
  /// before deleted ones were marked has no versions instead.)
  bool get available => !deleted && versionIds.isNotEmpty;

  bool matches(String? workoutId) =>
      workoutId != null && (workoutId == id || versionIds.contains(workoutId));

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version_ids': versionIds,
    'archived': archived,
    'deleted': deleted,
  };
}

/// What's planned: a workout, or a run or ride with an optional target.
class Planned {
  const Planned.workout(PlannedWorkout this.workout)
    : kind = PlanKind.workout,
      targetDistanceM = null,
      targetDurationS = null;

  const Planned.cardio(this.kind, {this.targetDistanceM, this.targetDurationS})
    : workout = null;

  factory Planned.fromJson(Map<String, dynamic> json) {
    final kind = PlanKind.parse(json['kind'] as String);
    if (kind == PlanKind.workout) {
      // A workout that's since been deleted keeps its id and versions.
      return Planned.workout(
        json['workout'] == null
            ? PlannedWorkout.deleted(
                json['workout_id'] as String,
                (json['workout_version_ids'] as List? ?? const [])
                    .cast<String>(),
              )
            : PlannedWorkout.fromJson(json['workout'] as Map<String, dynamic>),
      );
    }
    return Planned.cardio(
      kind,
      targetDistanceM: (json['target_distance_m'] as num?)?.toDouble(),
      targetDurationS: json['target_duration_s'] as int?,
    );
  }

  final PlanKind kind;
  final PlannedWorkout? workout;
  final double? targetDistanceM;
  final int? targetDurationS;

  bool get isWorkout => kind == PlanKind.workout;

  /// For the API, which ignores 'workout'; it's kept for the phone's copy.
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'workout_id': workout?.id,
    'target_distance_m': targetDistanceM,
    'target_duration_s': targetDurationS,
    'workout': workout?.toJson(),
  };

  /// e.g. "PT + Legs", "Run", "Ride"
  String get name => switch (kind) {
    PlanKind.workout => workout!.name,
    PlanKind.running => 'Run',
    PlanKind.cycling => 'Ride',
  };

  /// e.g. "5.00 km", "40 min"; null without a target.
  String? target(String unit) {
    if (targetDistanceM case final m?) return formatDistance(m, unit);
    if (targetDurationS case final s?) return formatMinutes(s);
    return null;
  }

  /// e.g. "Run · 5.00 km"
  String label(String unit) => [name, ?target(unit)].join(' · ');
}

/// e.g. "40 min", "1 h 30 min"
String formatMinutes(int seconds) {
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  return m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
}

/// One item in the weekly template, e.g. "PT + Legs on Mondays".
class Slot {
  const Slot({
    required this.id,
    required this.weekday,
    required this.position,
    required this.planned,
    required this.activeFrom,
    this.activeUntil,
  });

  factory Slot.fromJson(Map<String, dynamic> json) => Slot(
    id: json['id'] as String,
    weekday: json['weekday'] as int,
    position: json['position'] as int,
    planned: Planned.fromJson(json),
    activeFrom: parseDate(json['active_from'] as String),
    activeUntil: json['active_until'] == null
        ? null
        : parseDate(json['active_until'] as String),
  );

  final String id;

  /// The day of the plan's week: 0 = Sunday … 6 = Saturday.
  final int weekday;
  final int position;
  final Planned planned;

  /// In force from this day up to, not including, [activeUntil].
  final DateTime activeFrom;
  final DateTime? activeUntil;

  Map<String, dynamic> toJson() => {
    'id': id,
    'weekday': weekday,
    'position': position,
    ...planned.toJson(),
    'active_from': formatDate(activeFrom),
    'active_until': activeUntil == null ? null : formatDate(activeUntil!),
  };

  bool appliesOn(DateTime day) =>
      day.weekday - 1 == weekday &&
      !day.isBefore(activeFrom) &&
      (activeUntil == null || day.isBefore(activeUntil!));
}

/// Something planned on a particular day.
class PlanItem {
  const PlanItem({
    required this.planned,
    this.slotId,
    this.runItemId,
    this.skipped = false,
    this.movedTo,
    this.movedFrom,
    this.dismissed = false,
  });

  factory PlanItem.fromJson(Map<String, dynamic> json) => PlanItem(
    planned: Planned.fromJson(json),
    slotId: json['slot_id'] as String?,
    runItemId: json['run_item_id'] as String?,
    skipped: (json['skipped'] ?? false) as bool,
    movedTo: json['moved_to'] == null
        ? null
        : parseDate(json['moved_to'] as String),
    movedFrom: json['moved_from'] == null
        ? null
        : parseDate(json['moved_from'] as String),
    dismissed: (json['dismissed'] ?? false) as bool,
  );

  final Planned planned;

  /// The template slot it came from, if any.
  final String? slotId;

  /// Or the running plan item.
  final String? runItemId;

  /// From the weekly plan or a running plan, rather than added by hand.
  bool get fromPlan => slotId != null || runItemId != null;

  /// Still listed, faded, so it can be brought back.
  final bool skipped;

  /// Listed on [movedTo] now; here it's shown as moved.
  final DateTime? movedTo;
  final DateTime? movedFrom;

  /// Missed, and you said not to offer it again.
  final bool dismissed;

  /// Still meant to be done on this day.
  bool get active => !skipped && movedTo == null;

  PlanItem copyWith({
    bool? skipped,
    DateTime? Function()? movedTo,
    DateTime? Function()? movedFrom,
    bool? dismissed,
  }) => PlanItem(
    planned: planned,
    slotId: slotId,
    runItemId: runItemId,
    skipped: skipped ?? this.skipped,
    movedTo: movedTo == null ? this.movedTo : movedTo(),
    movedFrom: movedFrom == null ? this.movedFrom : movedFrom(),
    dismissed: dismissed ?? this.dismissed,
  );

  Map<String, dynamic> toJson() => {
    ...planned.toJson(),
    'slot_id': slotId,
    'run_item_id': runItemId,
    'skipped': skipped,
    'moved_to': movedTo == null ? null : formatDate(movedTo!),
    'moved_from': movedFrom == null ? null : formatDate(movedFrom!),
    'dismissed': dismissed,
  };
}

/// A run or ride on one day of one week of a running plan.
class RunItem {
  const RunItem({
    required this.id,
    required this.week,
    required this.weekday,
    required this.position,
    required this.planned,
    required this.activeFrom,
    this.activeUntil,
  });

  factory RunItem.fromJson(Map<String, dynamic> json) => RunItem(
    id: json['id'] as String,
    week: json['week'] as int,
    weekday: json['weekday'] as int,
    position: json['position'] as int,
    planned: Planned.fromJson(json),
    activeFrom: parseDate(json['active_from'] as String),
    activeUntil: json['active_until'] == null
        ? null
        : parseDate(json['active_until'] as String),
  );

  final String id;

  /// 0 = the plan's first week.
  final int week;

  /// The day of the plan's week: 0 = Sunday … 6 = Saturday.
  final int weekday;
  final int position;
  final Planned planned;

  /// This version is in force from this day up to, not including,
  /// [activeUntil]; saving a plan starts new versions from that day.
  final DateTime activeFrom;
  final DateTime? activeUntil;

  bool activeOn(DateTime day) =>
      !day.isBefore(activeFrom) &&
      (activeUntil == null || day.isBefore(activeUntil!));

  Map<String, dynamic> toJson() => {
    'id': id,
    'week': week,
    'weekday': weekday,
    'position': position,
    'kind': planned.kind.name,
    'target_distance_m': planned.targetDistanceM,
    'target_duration_s': planned.targetDurationS,
    'active_from': formatDate(activeFrom),
    'active_until': activeUntil == null ? null : formatDate(activeUntil!),
  };
}

/// A running plan: weeks of runs and rides, each week laid out on its own.
class RunPlan {
  const RunPlan({
    required this.id,
    required this.name,
    required this.startsOn,
    required this.weeks,
    required this.items,
  });

  factory RunPlan.fromJson(Map<String, dynamic> json) => RunPlan(
    id: json['id'] as String,
    name: json['name'] as String,
    startsOn: parseDate(json['starts_on'] as String),
    weeks: json['weeks'] as int,
    items: [
      for (final i in json['items'] as List)
        RunItem.fromJson(i as Map<String, dynamic>),
    ],
  );

  final String id;
  final String name;

  /// A Sunday.
  final DateTime startsOn;
  final int weeks;

  /// Every version; see [RunItem.activeOn].
  final List<RunItem> items;

  /// The day after its last day.
  DateTime get endsOn => addDays(startsOn, 7 * weeks);

  /// Its last day, a Saturday.
  DateTime get lastDay => addDays(endsOn, -1);

  bool covers(DateTime day) =>
      !dayOf(day).isBefore(startsOn) && dayOf(day).isBefore(endsOn);

  /// 0 for its first week; may be outside the plan.
  int weekOf(DateTime day) => (_daysFrom(day) / 7).floor();

  int _daysFrom(DateTime day) => daysBetween(startsOn, day);

  /// The Sunday [week] starts on.
  DateTime weekStart(int week) => addDays(startsOn, 7 * week);

  /// What's planned on [day], in order.
  List<RunItem> itemsOn(DateTime day) {
    day = dayOf(day);
    if (!covers(day)) return const [];
    final week = weekOf(day);
    return [
      for (final i in items)
        if (i.week == week &&
            i.weekday == daysBetween(weekStart(week), day) &&
            i.activeOn(day))
          i,
    ]..sort((a, b) => a.position.compareTo(b.position));
  }

  /// Whether every day of it is before [today].
  bool endedBy(DateTime today) => !dayOf(today).isBefore(endsOn);

  bool startedBy(DateTime today) => !dayOf(today).isBefore(startsOn);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'starts_on': formatDate(startsOn),
    'weeks': weeks,
    'items': [for (final i in items) i.toJson()],
  };
}

/// The plan as the API has it: template slots, running plans, and days
/// changed by hand.
class Schedule {
  Schedule({
    required this.slots,
    required Map<DateTime, List<PlanItem>> days,
    List<RunPlan> runPlans = const [],
  }) : days = Map.unmodifiable(days),
       runPlans = List<RunPlan>.unmodifiable(
         <RunPlan>[...runPlans]
           ..sort((a, b) => a.startsOn.compareTo(b.startsOn)),
       );

  factory Schedule.fromJson(Map<String, dynamic> json) => Schedule(
    slots: [
      for (final s in json['slots'] as List)
        Slot.fromJson(s as Map<String, dynamic>),
    ],
    days: {
      for (final d in json['days'] as List)
        parseDate(d['date'] as String): [
          for (final i in d['items'] as List)
            PlanItem.fromJson(i as Map<String, dynamic>),
        ],
    },
    runPlans: [
      for (final p in json['run_plans'] as List? ?? const [])
        RunPlan.fromJson(p as Map<String, dynamic>),
    ],
  );

  static final empty = Schedule(slots: const [], days: const {});

  /// Every running plan, earliest first. They don't overlap.
  final List<RunPlan> runPlans;

  /// The running plan [day] is in, if any.
  RunPlan? runPlanOn(DateTime day) =>
      runPlans.where((p) => p.covers(day)).firstOrNull;

  /// From the first running plan's start, they place the runs and rides; the
  /// weekly plan's are off, even between and after plans.
  bool templateCardioOff(DateTime day) =>
      runPlans.isNotEmpty && !dayOf(day).isBefore(runPlans.first.startsOn);

  RunPlan? runPlan(String id) => runPlans.where((p) => p.id == id).firstOrNull;

  /// As the API sends it, for the phone's copy.
  Map<String, dynamic> toJson() => {
    'slots': [for (final s in slots) s.toJson()],
    'days': [
      for (final MapEntry(key: day, value: items) in days.entries)
        {
          'date': formatDate(day),
          'items': [for (final i in items) i.toJson()],
        },
    ],
    'run_plans': [for (final p in runPlans) p.toJson()],
  };

  final List<Slot> slots;

  /// Changed by hand: these show exactly their own items.
  final Map<DateTime, List<PlanItem>> days;

  /// The template in force on [day], by weekday, in order.
  List<Slot> templateOn(DateTime day) {
    final current =
        [
          for (final s in slots)
            if (!day.isBefore(s.activeFrom) &&
                (s.activeUntil == null || day.isBefore(s.activeUntil!)))
              s,
        ]..sort(
          (a, b) => a.weekday != b.weekday
              ? a.weekday.compareTo(b.weekday)
              : a.position.compareTo(b.position),
        );
    return current;
  }

  /// What's planned on [day]: its own items if changed by hand, else the
  /// template's, then the running plan's.
  List<PlanItem> itemsOn(DateTime day) {
    day = dayOf(day);
    if (days[day] case final items?) return items;
    final cardioOff = templateCardioOff(day);
    return [
      for (final s
          in slots
              .where(
                (s) => s.appliesOn(day) && !(cardioOff && !s.planned.isWorkout),
              )
              .toList()
            ..sort((a, b) => a.position.compareTo(b.position)))
        PlanItem(planned: s.planned, slotId: s.id),
      for (final i in runPlanOn(day)?.itemsOn(day) ?? const <RunItem>[])
        PlanItem(planned: i.planned, runItemId: i.id),
    ];
  }

  bool changedByHand(DateTime day) => days.containsKey(dayOf(day));

  bool get hasTemplate => slots.any((s) => s.activeUntil == null);
}

// Dates, as the API sends them: the phone's local calendar dates.

DateTime parseDate(String s) {
  final [y, m, d] = s.split('-').map(int.parse).toList();
  return DateTime(y, m, d);
}

String formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

DateTime addDays(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

/// Calendar days from [from] to [to] (not hours, which daylight saving can
/// make 23 or 25 a day).
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

// What's been done

/// How an item stands, given what was done that day.
enum ItemState {
  /// Still to come (today or later).
  planned,

  /// Some of it done (a workout ended early).
  partial,
  done,

  /// Its day has passed with nothing done.
  missed,

  skipped,
  moved,
}

/// One item with how it stands, and what it matched.
class PlanEntry {
  PlanEntry({
    required this.day,
    required this.index,
    required this.item,
    required this.state,
    this.session,
    this.activity,
  });

  final DateTime day;

  /// Its place in the day's items.
  final int index;
  final PlanItem item;
  final ItemState state;

  /// The finished session or run that counts for it.
  final SessionSummary? session;
  final ActivitySummary? activity;

  /// From 0 to 1, for the completion ring.
  double get fraction => switch (state) {
    ItemState.done => 1,
    ItemState.partial => session!.fractionDone,
    _ => 0,
  };
}

/// A day's items with how each stands, plus anything done that day that
/// wasn't planned.
class PlanDay {
  PlanDay({
    required this.day,
    required this.entries,
    required this.extraSessions,
    required this.extraActivities,
  });

  final DateTime day;
  final List<PlanEntry> entries;
  final List<SessionSummary> extraSessions;
  final List<ActivitySummary> extraActivities;

  bool get isEmpty =>
      entries.isEmpty && extraSessions.isEmpty && extraActivities.isEmpty;
}

/// Matches [day]'s items with that day's finished sessions and runs.
///
/// A workout counts as done when a session of it was finished; one ended
/// early is partial. A run or ride counts when any run or ride arrived that
/// day, target hit or not.
PlanDay planDay(
  Schedule schedule,
  History history,
  DateTime day, {
  required DateTime today,
}) {
  day = dayOf(day);
  final items = schedule.itemsOn(day);
  final sessions = [
    for (final s in history.sessions)
      if (dayOf(s.startedAt) == day) s,
  ];
  final activities = [
    for (final a in history.activities)
      if (dayOf(a.startedAt) == day) a,
  ];
  final usedSessions = <SessionSummary>{};
  final usedActivities = <ActivitySummary>{};
  final entries = <PlanEntry>[];
  for (final (index, item) in items.indexed) {
    SessionSummary? session;
    ActivitySummary? activity;
    ItemState? state;
    if (item.movedTo != null) {
      state = ItemState.moved;
    } else if (item.skipped) {
      state = ItemState.skipped;
    } else if (item.planned.isWorkout) {
      final ofIt = [
        for (final s in sessions)
          if (!usedSessions.contains(s) &&
              item.planned.workout!.matches(s.workoutId))
            s,
      ];
      // The most complete one counts.
      ofIt.sort((a, b) => b.fractionDone.compareTo(a.fractionDone));
      if (ofIt.isNotEmpty) {
        session = ofIt.first;
        usedSessions.add(session);
        state = session.finishedAll ? ItemState.done : ItemState.partial;
      }
    } else {
      final sport = item.planned.kind.name;
      activity = activities
          .where((a) => a.sport == sport && !usedActivities.contains(a))
          .firstOrNull;
      if (activity != null) {
        usedActivities.add(activity);
        state = ItemState.done;
      }
    }
    state ??= day.isBefore(today) ? ItemState.missed : ItemState.planned;
    entries.add(
      PlanEntry(
        day: day,
        index: index,
        item: item,
        state: state,
        session: session,
        activity: activity,
      ),
    );
  }
  return PlanDay(
    day: day,
    entries: entries,
    extraSessions: [
      for (final s in sessions)
        if (!usedSessions.contains(s)) s,
    ],
    extraActivities: [
      for (final a in activities)
        if (!usedActivities.contains(a) && cardioKinds.contains(a.sport)) a,
    ],
  );
}

/// Sports a plan can have.
const cardioKinds = {'running', 'cycling'};

/// Missed items worth offering today: from earlier this week, and always
/// yesterday's, not dismissed and not done since. Oldest first. Older ones
/// aren't offered, since the week's plan comes round again.
///
/// [firstDayOfWeek] is 0 for Sunday, 1 for Monday.
List<PlanEntry> missedToOffer(
  Schedule schedule,
  History history, {
  required DateTime today,
  int firstDayOfWeek = 1,
}) {
  today = dayOf(today);
  final weekStart = weekOf(today, firstDayOfWeek);
  final yesterday = addDays(today, -1);
  final from = weekStart.isBefore(yesterday) ? weekStart : yesterday;
  final missed = <PlanEntry>[];
  for (var day = from; day.isBefore(today); day = addDays(day, 1)) {
    for (final e in planDay(schedule, history, day, today: today).entries) {
      if (e.state == ItemState.missed &&
          !e.item.dismissed &&
          !_doneSince(e.item.planned, history, day)) {
        missed.add(e);
      }
    }
  }
  return missed;
}

/// How many days back the plan is loaded, to cover [missedToOffer].
const missedLookback = 7;

/// Done in full on a later day (up to now), so there's nothing to make up.
bool _doneSince(Planned planned, History history, DateTime day) {
  final after = addDays(day, 1);
  if (planned.isWorkout) {
    return history.sessions.any(
      (s) =>
          !dayOf(s.startedAt).isBefore(after) &&
          s.finishedAll &&
          planned.workout!.matches(s.workoutId),
    );
  }
  return history.activities.any(
    (a) => !dayOf(a.startedAt).isBefore(after) && a.sport == planned.kind.name,
  );
}

// Changes, as whole days to send to the API

/// Days to save, by date; a null list means "follow the template again".
typedef DayChanges = Map<DateTime, List<PlanItem>?>;

/// Skip or bring back an item.
DayChanges setSkipped(
  Schedule schedule,
  DateTime day,
  int index, {
  required bool skipped,
}) {
  final items = [...schedule.itemsOn(day)];
  items[index] = items[index].copyWith(skipped: skipped);
  return {dayOf(day): items};
}

/// Don't offer a missed item again.
DayChanges dismiss(Schedule schedule, DateTime day, int index) {
  final items = [...schedule.itemsOn(day)];
  items[index] = items[index].copyWith(dismissed: true);
  return {dayOf(day): items};
}

/// Add something to a day, at the end.
DayChanges addItem(Schedule schedule, DateTime day, Planned planned) => {
  dayOf(day): [...schedule.itemsOn(day), PlanItem(planned: planned)],
};

/// Take an item off a day completely. Items from a plan are skipped instead,
/// so the day doesn't quietly lose them; one moved here goes back.
DayChanges removeItem(Schedule schedule, DateTime day, int index) {
  day = dayOf(day);
  final item = schedule.itemsOn(day)[index];
  if (item.movedFrom case final origin?) {
    return moveItem(schedule, day, index, origin);
  }
  if (item.fromPlan) {
    return setSkipped(schedule, day, index, skipped: true);
  }
  return {
    day: [...schedule.itemsOn(day)]..removeAt(index),
  };
}

/// Move an item to another day, where it goes at the end. The original day
/// keeps it, shown as moved, so it's clear where it went. Moving it back to
/// where it came from undoes the move.
DayChanges moveItem(Schedule schedule, DateTime from, int index, DateTime to) {
  from = dayOf(from);
  to = dayOf(to);
  if (from == to) return {};
  final fromItems = [...schedule.itemsOn(from)];
  final item = fromItems.removeAt(index);
  final origin = item.movedFrom;
  final changes = <DateTime, List<PlanItem>?>{};

  if (origin == null) {
    // Leave a "moved to" marker where it was.
    fromItems.insert(
      index,
      item.copyWith(movedTo: () => to, skipped: false, dismissed: false),
    );
  } else {
    // It was moved here: update the marker on its original day.
    final originItems = [...schedule.itemsOn(origin)];
    final marker = _markerIndex(originItems, item, from);
    if (marker != null) {
      originItems[marker] = to == origin
          ? originItems[marker].copyWith(movedTo: () => null)
          : originItems[marker].copyWith(movedTo: () => to);
      changes[origin] = originItems;
    }
  }
  changes[from] = fromItems;
  if (to != origin) {
    changes[to] = [
      ...(changes[to] ?? schedule.itemsOn(to)),
      item.copyWith(
        movedFrom: () => origin ?? from,
        movedTo: () => null,
        skipped: false,
        dismissed: false,
      ),
    ];
  }
  return changes;
}

/// The item on its original day that says it moved to [movedTo].
int? _markerIndex(List<PlanItem> items, PlanItem moved, DateTime movedTo) {
  for (final (i, item) in items.indexed) {
    if (item.movedTo == movedTo &&
        item.planned.kind == moved.planned.kind &&
        item.planned.workout?.id == moved.planned.workout?.id) {
      return i;
    }
  }
  return null;
}

/// Put a moved item back on [day], where its marker is.
DayChanges undoMove(Schedule schedule, DateTime day, int index) {
  day = dayOf(day);
  final marker = schedule.itemsOn(day)[index];
  final to = marker.movedTo;
  if (to == null) return {};
  for (final (i, item) in schedule.itemsOn(to).indexed) {
    if (item.movedFrom == day &&
        item.planned.kind == marker.planned.kind &&
        item.planned.workout?.id == marker.planned.workout?.id) {
      return moveItem(schedule, to, i, day);
    }
  }
  // Its copy is gone: just clear the marker.
  final items = [...schedule.itemsOn(day)];
  items[index] = marker.copyWith(movedTo: () => null);
  return {day: items};
}

/// Change what an item is, e.g. a run's target.
DayChanges setPlanned(
  Schedule schedule,
  DateTime day,
  int index,
  Planned planned,
) {
  final items = [...schedule.itemsOn(day)];
  final old = items[index];
  items[index] = PlanItem(
    planned: planned,
    slotId: old.slotId,
    runItemId: old.runItemId,
    skipped: old.skipped,
    movedTo: old.movedTo,
    movedFrom: old.movedFrom,
    dismissed: old.dismissed,
  );
  return {dayOf(day): items};
}

/// Bring a missed item to today.
DayChanges doToday(
  Schedule schedule,
  DateTime missedDay,
  int index, {
  required DateTime today,
}) => moveItem(schedule, missedDay, index, today);

/// [schedule] with [changes] applied, to show straight away while the API
/// saves them.
Schedule applyChanges(Schedule schedule, DayChanges changes) => Schedule(
  slots: schedule.slots,
  runPlans: schedule.runPlans,
  days: {
    ...schedule.days,
    for (final MapEntry(key: day, value: items) in changes.entries) day: ?items,
  }..removeWhere((day, _) => changes.containsKey(day) && changes[day] == null),
);

/// The API's body for saving [changes].
Map<String, dynamic> daysBody(DayChanges changes) => {
  'days': [
    for (final MapEntry(key: day, value: items) in changes.entries)
      {
        'date': formatDate(day),
        'items': items == null ? null : [for (final i in items) i.toJson()],
      },
  ],
};

// The weekly template, as edited

/// A template slot being edited: just what's planned and on which weekday.
class TemplateEntry {
  const TemplateEntry(this.weekday, this.planned);

  /// 0 = Monday … 6 = Sunday.
  final int weekday;
  final Planned planned;

  Map<String, dynamic> toJson() => {'weekday': weekday, ...planned.toJson()};
}

/// The template in force from [today], for editing.
List<TemplateEntry> currentTemplate(Schedule schedule, DateTime today) => [
  for (final s in schedule.templateOn(dayOf(today)))
    TemplateEntry(s.weekday, s.planned),
];

// After a workout

/// Whether [workoutId] (any version) is planned on [day].
bool plannedOn(Schedule schedule, DateTime day, String? workoutId) => schedule
    .itemsOn(day)
    .any((i) => i.active && (i.planned.workout?.matches(workoutId) ?? false));

/// The next workout still to do on [today], other than [justDone]: what to
/// offer once a workout finishes.
PlannedWorkout? nextWorkoutToday(
  Schedule schedule,
  History history, {
  required DateTime today,
  required String? justDone,
}) {
  for (final e in planDay(schedule, history, today, today: today).entries) {
    final w = e.item.planned.workout;
    if (w != null &&
        !w.archived &&
        !w.matches(justDone) &&
        e.state == ItemState.planned) {
      return w;
    }
  }
  return null;
}
