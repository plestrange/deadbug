"""What an exercise is done with, and exercises merged because only that differed.

An exercise lists the resistances it can be done with; one you could just pick up instead
(a kettlebell for a dumbbell) is a resistance of the same exercise. Barbells, cables and
machines aren't: those stay separate exercises, linked by link_group so Swap offers them
first. An exercise with no resistances works as before, with a weight or a band or neither.

Bodyweight lifts such as pull-ups are done with "loaded_bodyweight": a weight that's added,
or below zero, assistance; none is plain bodyweight. For an exercise that offers it, it takes
over from "bodyweight" and "weight", here when reading sets logged with those.

A merged exercise keeps its row and everything that points at it; merged_into_id says which
exercise to show instead, and default_resistance what it was done with. So nothing is
rewritten, a merge is undone by clearing merged_into_id, and a phone still holding an old ID
can upload it.
"""

import uuid
from typing import Any

from sqlalchemy import ColumnElement, any_, case, func, literal, select
from sqlalchemy.orm import Session as DbSession
from sqlalchemy.orm import aliased

from deadbug_api.models import Exercise, Session, SessionBlock, SessionExercise, SetLog, User
from deadbug_api.models.exercises import RESISTANCES
from deadbug_api.units import from_kg

LOADED = "loaded_bodyweight"
WEIGHTED = frozenset(RESISTANCES) - {"bodyweight", "band"}

# What loaded_bodyweight takes over from.
_NOW_LOADED = ("bodyweight", "weight")

# The exercise as shown, for a row that may have been merged.
shown_id = func.coalesce(Exercise.merged_into_id, Exercise.id)


def shown(db: DbSession, exercise: Exercise) -> Exercise:
    """The exercise itself, or the one it was merged into."""
    if exercise.merged_into_id is None:
        return exercise
    return db.get(Exercise, exercise.merged_into_id)


def in_use(exercise: Exercise, stored: str | None, *, weight: bool, band: bool = False):
    """What an entry in a workout is done with. [exercise] is the row it names, merged or not;
    one saved before resistances existed goes by whether it has a weight."""
    usual = exercise.default_resistance
    if stored is not None:
        loaded = LOADED in (usual, *(exercise.resistances or ()))
        return LOADED if loaded and stored in _NOW_LOADED else stored
    if usual is None:
        return None
    if band and "band" in exercise.resistances:
        return "band"
    if usual in WEIGHTED and not weight and "bodyweight" in exercise.resistances:
        return "bodyweight"
    if usual == "bodyweight" and weight:
        return next((r for r in ("kettlebell", "dumbbell") if r in exercise.resistances), usual)
    return usual


def of_set() -> ColumnElement[str | None]:
    """What a set was done with, the same way: for a query joining SetLog, SessionExercise
    and the Exercise it names."""

    def allows(r: str) -> ColumnElement[bool]:
        return literal(r) == any_(Exercise.resistances)

    usual = Exercise.default_resistance
    kind = func.coalesce(
        SetLog.resistance,
        SessionExercise.resistance,
        case(
            (usual.is_(None), None),
            (SetLog.band_id.is_not(None) & allows("band"), "band"),
            (
                usual.in_(WEIGHTED) & SetLog.weight_kg.is_(None) & allows("bodyweight"),
                "bodyweight",
            ),
            (
                (usual == "bodyweight") & SetLog.weight_kg.is_not(None) & allows("kettlebell"),
                "kettlebell",
            ),
            (
                (usual == "bodyweight") & SetLog.weight_kg.is_not(None) & allows("dumbbell"),
                "dumbbell",
            ),
            else_=usual,
        ),
    )
    loaded = allows(LOADED) | (usual == LOADED)
    return case((kind.in_(_NOW_LOADED) & loaded, LOADED), else_=kind)


def last_sets(
    db: DbSession, user: User, excluding: uuid.UUID | None = None
) -> dict[uuid.UUID, dict[str, dict[str, Any]]]:
    """Your most recent live set of each exercise with each resistance ("" without one),
    leaving out the session [excluding] if given."""
    kind = of_set().label("resistance")
    exercise = shown_id.label("shown_id")
    latest = (
        select(
            SetLog.id,
            exercise,
            kind,
            func.row_number()
            .over(partition_by=(exercise, kind), order_by=(SetLog.completed_at.desc(), SetLog.id))
            .label("nth"),
        )
        .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
        .join(Exercise, Exercise.id == SessionExercise.exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .join(Session, Session.id == SessionBlock.session_id)
        .where(
            Session.user_id == user.id,
            Session.deleted_at.is_(None),
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SetLog.deleted_at.is_(None),
            *([Session.id != excluding] if excluding is not None else []),
        )
        .subquery()
    )
    log = aliased(SetLog)
    lasts: dict[uuid.UUID, dict[str, dict[str, Any]]] = {}
    for row, exercise_id, resistance in db.execute(
        select(log, latest.c.shown_id, latest.c.resistance)
        .join(latest, latest.c.id == log.id)
        .where(latest.c.nth == 1)
    ):
        lasts.setdefault(exercise_id, {})[resistance or ""] = {
            "reps": row.reps,
            "duration_s": row.duration_s,
            "weight": None if row.weight_kg is None else from_kg(row.weight_kg, row.weight_unit),
            "weight_unit": row.weight_unit,
            "band_id": row.band_id,
            "completed_at": row.completed_at,
        }
    return lasts
