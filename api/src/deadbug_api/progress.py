"""Progress per exercise, calculated from the logged sets of finished workouts.

Each workout an exercise was done in is one point: its best set, by the exercise's measure.
The measure is the heaviest weight if any set had one, else the band if any set had one,
else the longest hold if any set was timed, else the most reps. Nothing derived is stored.

By band, the best set is on the heaviest band (the lightest, if the band assists), then with
the most reps or the longest hold on it; the point's value is that band's place in its set.

An exercise done with several things (deadbug_api.resistance) has a line for each, with its
own measure, since 15 bodyweight reps and 8 with a kettlebell don't compare.
"""

import uuid
from collections import defaultdict
from decimal import Decimal
from typing import Any, Literal

from sqlalchemy import select

from deadbug_api import bands, resistance, schemas
from deadbug_api.models import Exercise, Session, SessionBlock, SessionExercise, SetLog, User
from deadbug_api.models.enums import SessionStatus, WeightUnit
from deadbug_api.sessions import SET_FIELDS
from deadbug_api.units import from_kg

Measure = Literal["weight", "band", "duration", "reps"]

UNFINISHED = (SessionStatus.in_progress, SessionStatus.paused)


def _logged(user: User, exercise_id: uuid.UUID | None = None):
    """Live sets from your finished, live workouts, with their exercise and workout."""
    query = (
        select(
            SetLog,
            resistance.shown_id,
            resistance.of_set(),
            Session.id,
            Session.started_at,
        )
        .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
        .join(Exercise, Exercise.id == SessionExercise.exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .join(Session, Session.id == SessionBlock.session_id)
        .where(
            Session.user_id == user.id,
            Session.status.not_in(UNFINISHED),
            Session.deleted_at.is_(None),
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SetLog.deleted_at.is_(None),
        )
        .order_by(Session.started_at, Session.id, SetLog.completed_at, SetLog.round)
    )
    if exercise_id is not None:
        query = query.where(resistance.shown_id == exercise_id)
    return query


def measure_of(sets: list[SetLog], exercise: Exercise) -> Measure:
    """What a set is judged by: from what was logged, or the exercise's defaults if nothing was."""
    if any(s.weight_kg is not None for s in sets):
        return "weight"
    if any(s.band_id is not None for s in sets):
        return "band"
    if any(s.duration_s is not None for s in sets):
        return "duration"
    if sets:
        return "reps"
    if exercise.tracks_weight:
        return "weight"
    if exercise.band_kind_id is not None:
        return "band"
    return "duration" if exercise.tracks_duration and not exercise.tracks_reps else "reps"


def _line(
    exercise: Exercise,
    done_with: str | None,
    by_session: dict[uuid.UUID, tuple[Any, list[SetLog]]],
    with_sets: bool,
    unit: WeightUnit,
    rank: dict[uuid.UUID, int],
) -> dict[str, Any]:
    """Weights are in [unit], the user's chosen unit, whatever they were entered in. [rank]
    is each band's place in its set."""
    all_sets = [s for _, sets in by_session.values() for s in sets]
    measure = measure_of(all_sets, exercise)

    def best_on_band(sets: list[SetLog]) -> SetLog | None:
        banded = [s for s in sets if s.band_id is not None]
        if not banded:
            return None

        def key(s: SetLog) -> tuple[int, int]:
            place = rank.get(s.band_id, 0)
            return (-place if exercise.band_assists else place, s.reps or s.duration_s or 0)

        return max(banded, key=key)

    def best(sets: list[SetLog]) -> Decimal | int | None:
        if measure == "band":
            top = best_on_band(sets)
            return None if top is None else rank.get(top.band_id, 0)
        if measure == "weight":
            kg = max((s.weight_kg for s in sets if s.weight_kg is not None), default=None)
            return None if kg is None else from_kg(kg, unit)
        values = [s.duration_s if measure == "duration" else s.reps for s in sets]
        return max((v for v in values if v is not None), default=None)

    points = []
    for session_id, (started_at, sets) in by_session.items():
        value = best(sets)
        if value is None:
            continue  # e.g. reps logged once for an exercise now judged by weight
        point: dict[str, Any] = {
            "session_id": session_id,
            "started_at": started_at,
            "value": value,
        }
        if measure == "band":
            top = best_on_band(sets)
            point |= {"band_id": top.band_id, "reps": top.reps, "duration_s": top.duration_s}
        if with_sets:
            point["sets"] = [
                {
                    "id": s.id,
                    **{f: getattr(s, f) for f in SET_FIELDS},
                    "resistance": done_with,
                    "weight": None if s.weight_kg is None else from_kg(s.weight_kg, unit),
                    "weight_unit": None if s.weight_kg is None else unit,
                    "weight_kg": s.weight_kg,
                }
                for s in sets
            ]
        points.append(point)
    return {
        "resistance": done_with,
        "measure": measure,
        "weight_unit": unit if measure == "weight" else None,
        "band_assists": measure == "band" and exercise.band_assists,
        "points": points,
    }


# One exercise's sets: resistance -> workout ID -> (when it started, its sets), in order.
Lines = dict[str | None, dict[uuid.UUID, tuple[Any, list[SetLog]]]]


def _by_exercise(db, query) -> dict[uuid.UUID, Lines]:
    grouped: dict[uuid.UUID, Lines] = defaultdict(lambda: defaultdict(dict))
    for log, exercise_id, done_with, session_id, started_at in db.execute(query):
        grouped[exercise_id][done_with].setdefault(session_id, (started_at, []))[1].append(log)
    return grouped


def _progress(
    exercise: Exercise, by_resistance: Lines, with_sets: bool, unit: WeightUnit, rank
) -> dict[str, Any]:
    if not exercise.resistances:  # one line, even if it once had a choice
        merged: dict[uuid.UUID, tuple[Any, list[SetLog]]] = {}
        for sessions in by_resistance.values():
            for session_id, (started_at, sets) in sessions.items():
                merged.setdefault(session_id, (started_at, []))[1].extend(sets)
        merged = dict(sorted(merged.items(), key=lambda s: s[1][0]))
        line = _line(exercise, None, merged, with_sets, unit, rank)
        return {"exercise_id": exercise.id, "name": exercise.name, **line}
    lines = [
        _line(exercise, done_with or exercise.default_resistance, sessions, with_sets, unit, rank)
        for done_with, sessions in by_resistance.items()
    ]
    lines = [line for line in lines if line["points"]]
    lines.sort(key=lambda line: line["points"][-1]["started_at"], reverse=True)
    first = lines[0] if lines else _line(exercise, None, {}, with_sets, unit, rank)
    return {"exercise_id": exercise.id, "name": exercise.name, **first, "lines": lines}


def all_progress(db, user: User) -> list[schemas.ExerciseProgress]:
    """Every exercise you've logged, most recently done first."""
    grouped = _by_exercise(db, _logged(user))
    exercises = db.scalars(select(Exercise).where(Exercise.id.in_(list(grouped))))
    exercises = {e.id: e for e in exercises}
    rank = _ranks(db, grouped.values())
    progress = [
        schemas.ExerciseProgress.model_validate(
            _progress(exercises[ex_id], lines, False, user.default_weight_unit, rank)
        )
        for ex_id, lines in grouped.items()
    ]
    progress = [p for p in progress if p.points]
    return sorted(progress, key=lambda p: (-p.points[-1].started_at.timestamp(), p.name))


def exercise_progress(db, user: User, exercise: Exercise) -> schemas.ExerciseProgressDetail:
    lines = _by_exercise(db, _logged(user, exercise.id)).get(exercise.id, {})
    return schemas.ExerciseProgressDetail.model_validate(
        _progress(exercise, lines, True, user.default_weight_unit, _ranks(db, [lines]))
    )


def _ranks(db, grouped) -> dict[uuid.UUID, int]:
    """Each logged band's place in its set."""
    return bands.ranks(
        db,
        {
            s.band_id
            for lines in grouped
            for sessions in lines.values()
            for _, sets in sessions.values()
            for s in sets
        }
        - {None},
    )
