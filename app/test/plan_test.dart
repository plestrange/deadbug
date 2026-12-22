import 'package:deadbug/activities/activity.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/plan/plan.dart';
import 'package:deadbug/plan/reminders.dart';
import 'package:flutter_test/flutter_test.dart';

// Monday 30 November 2026.
final mon = DateTime(2026, 11, 30);
final tue = addDays(mon, 1);
final wed = addDays(mon, 2);
final thu = addDays(mon, 3);

const legs = PlannedWorkout(
  id: 'legs-2',
  name: 'PT + Legs',
  versionIds: ['legs-1', 'legs-2'],
);
const hinge = PlannedWorkout(
  id: 'hinge-1',
  name: 'PT + Hinge',
  versionIds: ['hinge-1'],
);

Slot slot(
  String id,
  int weekday,
  Planned planned, {
  int position = 0,
  DateTime? from,
  DateTime? until,
}) => Slot(
  id: id,
  weekday: weekday,
  position: position,
  planned: planned,
  activeFrom: from ?? DateTime(2026, 11, 1),
  activeUntil: until,
);

/// Legs on Mondays, Hinge on Wednesdays, a 5 km run on Tuesdays.
final weekly = Schedule(
  slots: [
    slot('s-legs', 0, const Planned.workout(legs)),
    slot('s-hinge', 2, const Planned.workout(hinge)),
    slot(
      's-run',
      1,
      const Planned.cardio(PlanKind.running, targetDistanceM: 5000),
    ),
  ],
  days: const {},
);

SessionSummary session(
  String workoutId,
  DateTime at, {
  int done = 10,
  int planned = 10,
}) => SessionSummary(
  id: 'session-$workoutId-$at',
  workoutId: workoutId,
  name: workoutId,
  status: 'completed',
  startedAt: at,
  exerciseCount: 5,
  exercisesDone: 5,
  roundsPlanned: planned,
  roundsDone: done,
);

ActivitySummary activity(String sport, DateTime at) => ActivitySummary(
  id: 'a-$sport-$at',
  sport: sport,
  startedAt: at,
  endedAt: at.add(const Duration(minutes: 30)),
  durationS: 1800,
  distanceM: 4200,
);

History history({
  List<SessionSummary> sessions = const [],
  List<ActivitySummary> activities = const [],
}) => History(sessions, activities: activities);

void main() {
  group('filling days from the template', () {
    test('each weekday gets its slots', () {
      expect(weekly.itemsOn(mon).map((i) => i.planned.name), ['PT + Legs']);
      expect(weekly.itemsOn(tue).single.planned.label('km'), 'Run · 5.00 km');
      expect(weekly.itemsOn(thu), isEmpty);
      expect(weekly.itemsOn(mon).single.slotId, 's-legs');
    });

    test('slots only apply in their date range', () {
      final s = Schedule(
        slots: [
          slot('old', 0, const Planned.workout(legs), until: mon),
          slot('new', 0, const Planned.workout(hinge), from: mon),
        ],
        days: const {},
      );
      expect(s.itemsOn(addDays(mon, -7)).single.planned.name, 'PT + Legs');
      expect(s.itemsOn(mon).single.planned.name, 'PT + Hinge');
      expect(currentTemplate(s, mon).single.planned.name, 'PT + Hinge');
    });

    test('a day changed by hand ignores the template', () {
      final s = Schedule(slots: weekly.slots, days: {mon: const []});
      expect(s.itemsOn(mon), isEmpty);
      expect(s.changedByHand(mon), isTrue);
      expect(s.itemsOn(addDays(mon, 7)).single.planned.name, 'PT + Legs');
    });
  });

  test('a template save, shown as the API stores it', () {
    final dec7 = DateTime(2026, 12, 7);
    final before = Schedule(
      slots: [
        slot('old', 0, const Planned.workout(legs)), // in force
        slot(
          'ended',
          1,
          const Planned.workout(hinge),
          until: DateTime(2026, 11, 20),
        ),
        slot(
          'later',
          2,
          const Planned.workout(hinge),
          from: DateTime(2026, 12, 9),
        ),
      ],
      days: const {},
      templateVersion: 'v1',
    );
    final after = before.withTemplate(dec7, [
      slot('new', 3, const Planned.workout(legs), from: dec7),
    ], 'v2');
    expect(after.templateVersion, 'v2');
    // What was in force ends at the save; one that hadn't started is gone.
    expect(
      [for (final s in after.slots) (s.id, s.activeUntil)],
      [('old', dec7), ('ended', DateTime(2026, 11, 20)), ('new', null)],
    );
  });

  group('what counts as done', () {
    test('a workout finished that day, any version', () {
      final day = planDay(
        weekly,
        history(
          sessions: [session('legs-1', mon.add(const Duration(hours: 8)))],
        ),
        mon,
        today: tue,
      );
      expect(day.entries.single.state, ItemState.done);
      expect(day.extraSessions, isEmpty);
    });

    test('ended early is partial, with how much was done', () {
      final day = planDay(
        weekly,
        history(
          sessions: [
            session('legs-2', mon.add(const Duration(hours: 8)), done: 4),
          ],
        ),
        mon,
        today: mon,
      );
      expect(day.entries.single.state, ItemState.partial);
      expect(day.entries.single.fraction, 0.4);
    });

    test(
      'a different workout is shown beside it; the planned one is missed',
      () {
        final day = planDay(
          weekly,
          history(
            sessions: [session('hinge-1', mon.add(const Duration(hours: 8)))],
          ),
          mon,
          today: tue,
        );
        expect(day.entries.single.state, ItemState.missed);
        expect(day.extraSessions.single.workoutId, 'hinge-1');
      },
    );

    test('later today is still planned, not missed', () {
      final day = planDay(weekly, history(), mon, today: mon);
      expect(day.entries.single.state, ItemState.planned);
    });

    test('any run that day counts, target hit or not', () {
      final day = planDay(
        weekly,
        history(
          activities: [activity('running', tue.add(const Duration(hours: 7)))],
        ),
        tue,
        today: wed,
      );
      expect(day.entries.single.state, ItemState.done);
      expect(day.entries.single.activity!.distanceM, 4200);
    });

    test('a ride doesn\'t count for a planned run', () {
      final day = planDay(
        weekly,
        history(
          activities: [activity('cycling', tue.add(const Duration(hours: 7)))],
        ),
        tue,
        today: wed,
      );
      expect(day.entries.single.state, ItemState.missed);
      expect(day.extraActivities.single.sport, 'cycling');
    });

    test('two of the same run each need their own', () {
      final s = Schedule(
        slots: [
          slot('a', 1, const Planned.cardio(PlanKind.running)),
          slot('b', 1, const Planned.cardio(PlanKind.running), position: 1),
        ],
        days: const {},
      );
      final day = planDay(
        s,
        history(
          activities: [activity('running', tue.add(const Duration(hours: 7)))],
        ),
        tue,
        today: wed,
      );
      expect(day.entries.map((e) => e.state), [
        ItemState.done,
        ItemState.missed,
      ]);
    });
  });

  group('missed items offered today', () {
    test('this week\'s missed items are offered, oldest first', () {
      final offered = missedToOffer(weekly, history(), today: thu);
      expect(offered.map((e) => (e.day, e.item.planned.name)), [
        (mon, 'PT + Legs'),
        (tue, 'Run'),
        (wed, 'PT + Hinge'),
      ]);
    });

    test('last week\'s aren\'t, except yesterday\'s', () {
      final sundays = Schedule(
        slots: [
          ...weekly.slots,
          slot('s-sun', 6, const Planned.cardio(PlanKind.cycling)),
        ],
        days: const {},
      );
      final nextMon = addDays(mon, 7);
      expect(
        missedToOffer(sundays, history(), today: nextMon).map((e) => e.day),
        [addDays(mon, 6)],
      );
      // With weeks starting on Sunday, Sunday is this week.
      expect(
        missedToOffer(
          sundays,
          history(),
          today: nextMon,
          firstDayOfWeek: 0,
        ).map((e) => e.day),
        [addDays(mon, 6)],
      );
      expect(
        missedToOffer(
          sundays,
          history(),
          today: addDays(nextMon, 1),
          firstDayOfWeek: 0,
        ).map((e) => e.day),
        [addDays(mon, 6), nextMon],
      );
    });

    test('not once it\'s been done since, or dismissed', () {
      final done = history(
        sessions: [session('legs-2', wed.add(const Duration(hours: 8)))],
      );
      final s = applyChanges(weekly, dismiss(weekly, tue, 0));
      final offered = missedToOffer(s, done, today: thu);
      expect(offered.map((e) => e.item.planned.name), ['PT + Hinge']);
    });

    test('skipped and moved items aren\'t missed', () {
      var s = applyChanges(weekly, setSkipped(weekly, mon, 0, skipped: true));
      s = applyChanges(s, moveItem(s, tue, 0, thu));
      final offered = missedToOffer(s, history(), today: thu);
      expect(offered.map((e) => e.item.planned.name), ['PT + Hinge']);
    });
  });

  group('changes', () {
    test('moving leaves a marker and adds it to the new day', () {
      final changes = moveItem(weekly, mon, 0, thu);
      expect(changes.keys, unorderedEquals([mon, thu]));
      expect(changes[mon]!.single.movedTo, thu);
      expect(changes[thu]!.single.movedFrom, mon);
      expect(changes[thu]!.single.slotId, 's-legs');

      final s = applyChanges(weekly, changes);
      expect(
        planDay(s, history(), mon, today: mon).entries.single.state,
        ItemState.moved,
      );
      expect(s.itemsOn(thu).single.planned.name, 'PT + Legs');
    });

    test('moving it again updates the marker; back home undoes the move', () {
      var s = applyChanges(weekly, moveItem(weekly, mon, 0, thu));
      s = applyChanges(s, moveItem(s, thu, 0, addDays(mon, 4)));
      expect(s.itemsOn(mon).single.movedTo, addDays(mon, 4));
      expect(s.itemsOn(thu), isEmpty);
      expect(s.itemsOn(addDays(mon, 4)).single.movedFrom, mon);

      s = applyChanges(s, moveItem(s, addDays(mon, 4), 0, mon));
      expect(s.itemsOn(mon).single.active, isTrue);
      expect(s.itemsOn(addDays(mon, 4)), isEmpty);
    });

    test('doing a missed one today', () {
      final s = applyChanges(weekly, doToday(weekly, mon, 0, today: thu));
      expect(s.itemsOn(thu).single.movedFrom, mon);
      expect(missedToOffer(s, history(), today: thu).map((e) => e.day), [
        tue,
        wed,
      ]);
    });

    test('adding goes at the end; removing a one-off takes it off', () {
      var s = applyChanges(
        weekly,
        addItem(weekly, mon, const Planned.cardio(PlanKind.cycling)),
      );
      expect(s.itemsOn(mon).map((i) => i.planned.name), ['PT + Legs', 'Ride']);
      s = applyChanges(s, removeItem(s, mon, 1));
      expect(s.itemsOn(mon).map((i) => i.planned.name), ['PT + Legs']);
    });

    test(
      'removing a template item skips it; removing a moved one sends it back',
      () {
        var s = applyChanges(weekly, removeItem(weekly, mon, 0));
        expect(s.itemsOn(mon).single.skipped, isTrue);

        s = applyChanges(weekly, moveItem(weekly, mon, 0, thu));
        s = applyChanges(s, removeItem(s, thu, 0));
        expect(s.itemsOn(mon).single.active, isTrue);
        expect(s.itemsOn(thu), isEmpty);
      },
    );

    test('undoing a move from its marker', () {
      var s = applyChanges(weekly, moveItem(weekly, mon, 0, thu));
      s = applyChanges(s, undoMove(s, mon, 0));
      expect(s.itemsOn(mon).single.active, isTrue);
      expect(s.itemsOn(thu), isEmpty);
    });

    test('changing a run\'s target keeps where it came from', () {
      final s = applyChanges(
        weekly,
        setPlanned(
          weekly,
          tue,
          0,
          const Planned.cardio(PlanKind.running, targetDurationS: 1800),
        ),
      );
      expect(s.itemsOn(tue).single.planned.label('km'), 'Run · 30 min');
      expect(s.itemsOn(tue).single.slotId, 's-run');
    });

    test('a null day follows the template again', () {
      var s = applyChanges(weekly, setSkipped(weekly, mon, 0, skipped: true));
      s = applyChanges(s, {mon: null});
      expect(s.changedByHand(mon), isFalse);
      expect(s.itemsOn(mon).single.active, isTrue);
    });

    test('the body the API takes', () {
      final body = daysBody(moveItem(weekly, mon, 0, thu));
      expect(body['days'], [
        {
          'date': '2026-11-30',
          'items': [
            {
              'kind': 'workout',
              'workout_id': 'legs-2',
              'target_distance_m': null,
              'target_duration_s': null,
              'workout': legs.toJson(),
              'slot_id': 's-legs',
              'run_item_id': null,
              'skipped': false,
              'moved_to': '2026-12-03',
              'moved_from': null,
              'dismissed': false,
            },
          ],
        },
        {
          'date': '2026-12-03',
          'items': [
            {
              'kind': 'workout',
              'workout_id': 'legs-2',
              'target_distance_m': null,
              'target_duration_s': null,
              'workout': legs.toJson(),
              'slot_id': 's-legs',
              'run_item_id': null,
              'skipped': false,
              'moved_to': null,
              'moved_from': '2026-11-30',
              'dismissed': false,
            },
          ],
        },
      ]);
    });
  });

  test('the phone\'s copy reads back the same', () {
    final s = applyChanges(weekly, moveItem(weekly, mon, 0, thu));
    final copy = Schedule.fromJson(s.toJson());
    expect(copy.toJson(), s.toJson());
    expect(
      copy.itemsOn(thu).single.planned.workout!.versionIds,
      legs.versionIds,
    );
  });

  test('parses what the API sends', () {
    final s = Schedule.fromJson({
      'slots': [
        {
          'id': 's1',
          'weekday': 0,
          'position': 0,
          'kind': 'workout',
          'workout_id': 'legs-1',
          'target_distance_m': null,
          'target_duration_s': null,
          'active_from': '2026-11-30',
          'active_until': null,
          'workout': {
            'id': 'legs-2',
            'name': 'PT + Legs',
            'version_ids': ['legs-1', 'legs-2'],
            'archived': false,
          },
        },
      ],
      'days': [
        {
          'date': '2026-12-01',
          'items': [
            {
              'id': 'i1',
              'kind': 'running',
              'workout_id': null,
              'target_distance_m': null,
              'target_duration_s': 2400,
              'slot_id': null,
              'skipped': false,
              'moved_to': null,
              'moved_from': null,
              'dismissed': false,
              'workout': null,
            },
          ],
        },
      ],
    });
    expect(s.itemsOn(mon).single.planned.workout!.id, 'legs-2');
    expect(s.itemsOn(tue).single.planned.label('km'), 'Run · 40 min');
  });

  group('a deleted workout', () {
    // Planned as version 1; edited to version 2, done on Monday, then deleted.
    final s = Schedule.fromJson({
      'slots': [
        {
          'id': 's1',
          'weekday': 0,
          'position': 0,
          'kind': 'workout',
          'workout_id': 'legs-1',
          'target_distance_m': null,
          'target_duration_s': null,
          'active_from': '2026-11-01',
          'active_until': null,
          'workout': null,
          'workout_version_ids': ['legs-1', 'legs-2'],
        },
      ],
      'days': <dynamic>[],
    });

    test('is shown as deleted and can\'t be started', () {
      final workout = s.itemsOn(mon).single.planned.workout!;
      expect(workout.name, 'Deleted workout');
      expect(workout.deleted, isTrue);
      expect(workout.available, isFalse);
    });

    test('a session of any of its versions still counts', () {
      final day = planDay(
        s,
        history(
          sessions: [session('legs-2', mon.add(const Duration(hours: 8)))],
        ),
        mon,
        today: wed,
      );
      expect(day.entries.single.state, ItemState.done);
      expect(day.extraSessions, isEmpty);
    });

    test('stays deleted in the phone\'s copy', () {
      final copy = Schedule.fromJson(s.toJson());
      final workout = copy.itemsOn(mon).single.planned.workout!;
      expect(workout.deleted, isTrue);
      expect(workout.versionIds, ['legs-1', 'legs-2']);
    });

    test(
      'from an API before versions were sent: no versions, not available',
      () {
        final old = Schedule.fromJson({
          'slots': [
            {
              ...(s.toJson()['slots'] as List).single as Map<String, dynamic>,
              'workout': null,
            }..remove('workout_version_ids'),
          ],
          'days': <dynamic>[],
        });
        final workout = old.itemsOn(mon).single.planned.workout!;
        expect(workout.versionIds, isEmpty);
        expect(workout.available, isFalse);
      },
    );
  });

  group('after a workout', () {
    final twoToday = Schedule(
      slots: [
        ...weekly.slots,
        slot(
          's-knee',
          0,
          const Planned.workout(
            PlannedWorkout(
              id: 'knee',
              name: "Runner's knee",
              versionIds: ['knee'],
            ),
          ),
          position: 1,
        ),
      ],
      days: const {},
    );

    test('offers the next workout planned today', () {
      expect(plannedOn(twoToday, mon, 'legs-1'), isTrue);
      expect(plannedOn(twoToday, mon, 'hinge-1'), isFalse);
      expect(
        nextWorkoutToday(
          twoToday,
          history(),
          today: mon,
          justDone: 'legs-2',
        )?.name,
        "Runner's knee",
      );
      expect(
        nextWorkoutToday(
          twoToday,
          history(),
          today: mon,
          justDone: 'knee',
        )?.name,
        'PT + Legs',
      );
    });

    test('not one ended early: you\'re done with it for the day', () {
      final early = history(
        sessions: [session('knee', mon.add(const Duration(hours: 7)), done: 4)],
      );
      expect(
        nextWorkoutToday(twoToday, early, today: mon, justDone: 'legs-2'),
        isNull,
      );
    });

    test('not one already finished, or anything on a day without more', () {
      final done = history(
        sessions: [session('knee', mon.add(const Duration(hours: 7)))],
      );
      expect(
        nextWorkoutToday(twoToday, done, today: mon, justDone: 'legs-2'),
        isNull,
      );
      expect(
        nextWorkoutToday(weekly, history(), today: tue, justDone: null),
        isNull,
      );
    });
  });

  group('morning reminder', () {
    test('each day\'s text, leaving out days with nothing planned', () {
      var s = applyChanges(
        weekly,
        addItem(weekly, mon, const Planned.cardio(PlanKind.running)),
      );
      s = applyChanges(s, setSkipped(s, wed, 0, skipped: true));
      final texts = reminderTexts(s, mon, 'km');
      expect(texts['2026-11-30'], 'PT + Legs · Run');
      expect(texts['2026-12-01'], 'Run · 5.00 km');
      expect(texts.containsKey('2026-12-02'), isFalse); // skipped
      expect(texts.containsKey('2026-12-03'), isFalse); // nothing planned
      expect(texts['2026-12-07'], 'PT + Legs');
      expect(texts.keys.last, '2026-12-09'); // two weeks' worth
    });
  });

  group('workouts to start', () {
    test('missed this past week through the next: current versions, once', () {
      final s = Schedule(
        slots: weekly.slots,
        days: {
          addDays(mon, -3): const [
            PlanItem(
              planned: Planned.workout(
                PlannedWorkout(id: 'core-1', name: 'Core'),
              ),
            ),
          ],
        },
      );
      expect(s.workoutsToStart(mon), {'legs-2', 'hinge-1', 'core-1'});
    });

    test('not a deleted workout, nor one beyond the week', () {
      final s = Schedule(
        slots: [
          slot(
            's-gone',
            0,
            Planned.workout(PlannedWorkout.deleted('gone-1', const ['gone-1'])),
          ),
        ],
        days: {
          addDays(mon, 7): const [PlanItem(planned: Planned.workout(hinge))],
        },
      );
      expect(s.workoutsToStart(mon), isEmpty);
    });
  });
}
