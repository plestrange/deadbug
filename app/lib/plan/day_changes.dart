// Changes to the plan, as whole days to show at once and send to the API.
part of 'plan.dart';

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
