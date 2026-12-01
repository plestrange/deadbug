"""Sessions: workouts as performed.

The phone owns a session. It starts one offline by copying a cached session template (a
workout version with every timer setting resolved) and uploads the whole session as a
snapshot whenever it changes. Saving a snapshot is idempotent: rows are matched on the
IDs the phone generated, rows missing from the snapshot are soft-deleted, and the same
snapshot saved twice changes nothing.
"""

import uuid
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import func, select, update
from sqlalchemy.dialects.postgresql import distinct_on
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DbSession

from deadbug_api import bands, plans, schemas
from deadbug_api.models import (
    Block,
    BlockExercise,
    Exercise,
    Session,
    SessionBlock,
    SessionExercise,
    SetLog,
    User,
    WorkoutBlock,
)
from deadbug_api.models.enums import BlockFlow, SessionStatus
from deadbug_api.units import from_kg, to_kg

# Template


def first_set(*values: int | None) -> int:
    """The first value that is set: e.g. exercise override, block override, account."""
    return next(v for v in values if v is not None)


def session_template(db: DbSession, user: User, workout_id: uuid.UUID) -> schemas.SessionTemplate:
    workout = plans.get_workout(db, user, workout_id)
    placements = db.scalars(
        select(WorkoutBlock)
        .where(WorkoutBlock.workout_id == workout.id, WorkoutBlock.deleted_at.is_(None))
        .order_by(WorkoutBlock.position)
    ).all()
    last = _last_sets(db, user)
    blocks = []
    for position, placement in enumerate(placements):
        block = db.get(Block, placement.block_id)
        rows = db.execute(
            select(BlockExercise, Exercise)
            .join(Exercise, Exercise.id == BlockExercise.exercise_id)
            .where(BlockExercise.block_id == block.id, BlockExercise.deleted_at.is_(None))
            .order_by(BlockExercise.position)
        ).all()
        blocks.append(
            {
                "source_block_id": block.id,
                "position": position,
                "name": block.name,
                "flow": block.flow,
                "rounds": first_set(placement.rounds_override, block.rounds),
                # Between rounds of a circuit, or between sets of one exercise.
                "rest_between_rounds_s": first_set(
                    block.rest_between_rounds_s_override,
                    user.default_rest_between_sets_s
                    if block.flow == BlockFlow.straight_sets
                    else user.default_rest_between_rounds_s,
                ),
                "rest_after_block_s": first_set(
                    placement.rest_after_block_s_override, user.default_rest_after_block_s
                ),
                "exercises": [
                    _template_exercise(be, exercise, i, block, user)
                    for i, (be, exercise) in enumerate(rows)
                ],
            }
        )
    for block in blocks:
        for exercise in block["exercises"]:
            exercise["last"] = last.get(exercise["exercise_id"])
    return schemas.SessionTemplate.model_validate(
        {
            "workout_id": workout.id,
            "name": workout.name,
            "default_weight_unit": user.default_weight_unit,
            "default_lead_in_s": user.default_lead_in_s,
            "default_switch_sides_s": user.default_switch_sides_s,
            "default_rest_after_exercise_s": user.default_rest_after_exercise_s,
            "blocks": blocks,
        }
    )


def _last_sets(db: DbSession, user: User) -> dict[uuid.UUID, dict[str, Any]]:
    """Each exercise's most recently completed live set, from your live sessions."""
    latest = (
        select(SetLog, SessionExercise.exercise_id)
        .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .join(Session, Session.id == SessionBlock.session_id)
        .where(
            Session.user_id == user.id,
            Session.deleted_at.is_(None),
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SetLog.deleted_at.is_(None),
        )
        .order_by(SessionExercise.exercise_id, SetLog.completed_at.desc(), SetLog.id)
        .ext(distinct_on(SessionExercise.exercise_id))
    )
    return {
        exercise_id: {
            "reps": log.reps,
            "duration_s": log.duration_s,
            "weight": _shown(log.weight_kg, log.weight_unit),
            "weight_unit": log.weight_unit,
            "band_id": log.band_id,
            "completed_at": log.completed_at,
        }
        for log, exercise_id in db.execute(latest)
    }


def _template_exercise(
    be: BlockExercise, exercise: Exercise, position: int, block: Block, user: User
) -> dict[str, Any]:
    # The exercise's set of bands now, in case it changed since the workout was saved.
    tracks_band = be.tracks_band and exercise.band_kind_id is not None
    return {
        "source_block_exercise_id": be.id,
        "exercise_id": be.exercise_id,
        "exercise_name": exercise.name,
        "tracks_band": tracks_band,
        "band_kind_id": exercise.band_kind_id if tracks_band else None,
        "target_band_id": be.target_band_id if tracks_band else None,
        "position": position,
        **{
            f: getattr(be, f)
            for f in (
                "tracks_reps",
                "tracks_duration",
                "tracks_weight",
                "tracks_distance",
                "target_reps",
                "target_reps_max",
                "target_duration_s",
                "target_weight_unit",
                "sides",
                "notes",
            )
        },
        "target_weight": _shown(be.target_weight_kg, be.target_weight_unit),
        "lead_in_s": first_set(
            be.lead_in_s_override, block.lead_in_s_override, user.default_lead_in_s
        ),
        "switch_sides_s": first_set(
            be.switch_sides_s_override, block.switch_sides_s_override, user.default_switch_sides_s
        ),
        "rest_after_exercise_s": first_set(
            be.rest_after_exercise_s_override,
            block.rest_after_exercise_s_override,
            user.default_rest_after_exercise_s,
        ),
    }


def _shown(kg, unit):
    return from_kg(kg, unit) if kg is not None else None


# Saving a snapshot

SESSION_FIELDS = (
    "workout_id",
    "name",
    "status",
    "started_at",
    "ended_at",
    "resume_round",
    "resume_side",
    "notes",
)
BLOCK_FIELDS = (
    "source_block_id",
    "position",
    "name",
    "flow",
    "rounds",
    "rest_between_rounds_s",
    "rest_after_block_s",
)
EXERCISE_FIELDS = (
    "exercise_id",
    "source_block_exercise_id",
    "position",
    "tracks_reps",
    "tracks_duration",
    "tracks_weight",
    "tracks_distance",
    "tracks_band",
    "band_kind_id",
    "target_reps",
    "target_reps_max",
    "target_duration_s",
    "target_weight_unit",
    "target_band_id",
    "sides",
    "lead_in_s",
    "switch_sides_s",
    "rest_after_exercise_s",
    "first_round",
    "notes",
    "status",
    "replaces_session_exercise_id",
)
SET_FIELDS = ("round", "side", "reps", "duration_s", "weight_unit", "band_id", "completed_at")


class _Conflict(HTTPException):
    def __init__(self, message: str) -> None:
        super().__init__(status.HTTP_409_CONFLICT, message)


def save_session(
    db: DbSession, user: User, session_id: uuid.UUID, body: schemas.SessionIn
) -> Session:
    """Create or update a session from the phone's snapshot. Commits."""
    try:
        session = _save(db, user, session_id, body)
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if exc.orig.diag.constraint_name == "uq_set_logs_session_exercise_id_round_side":
            raise _Conflict("Two sets are logged for the same round and side") from exc
        raise
    except Exception:
        db.rollback()
        raise
    return session


def _save(db: DbSession, user: User, session_id: uuid.UUID, body: schemas.SessionIn) -> Session:
    session = db.get(Session, session_id)
    if session is not None and (session.user_id != user.id or session.deleted_at is not None):
        raise _Conflict("This session ID is already in use")
    if body.workout_id is not None:
        plans.get_workout(db, user, body.workout_id)  # any version of your own
    _check_exercises(db, user, body)

    # Starting a workout pauses whichever one was running.
    if body.status == SessionStatus.in_progress:
        db.execute(
            update(Session)
            .where(
                Session.user_id == user.id,
                Session.id != session_id,
                Session.status == SessionStatus.in_progress,
                Session.deleted_at.is_(None),
            )
            .values(status=SessionStatus.paused, updated_at=func.now())
        )
    if session is None:
        session = Session(id=session_id, user_id=user.id)
        db.add(session)
    for f in SESSION_FIELDS:
        setattr(session, f, getattr(body, f))
    session.resume_session_exercise_id = None  # set below, once the exercises exist
    db.flush()

    existing = _existing_rows(db, session_id)
    wanted = _ids_in(body)
    # Soft-delete what the phone removed before writing the rest, so e.g. a set logged
    # again for the same round doesn't clash with the one it replaced.
    for model, rows in existing.items():
        for row_id, row in rows.items():
            if row_id not in wanted[model]:
                row.deleted_at = func.now()
    db.flush()

    for block_in in body.blocks:
        block = _upsert(db, SessionBlock, block_in.id, existing, session_id=session_id)
        _assign(block, block_in, BLOCK_FIELDS)
        db.flush()
        for ex_in in block_in.exercises:
            ex = _upsert(db, SessionExercise, ex_in.id, existing)
            ex.session_block_id = block.id  # an exercise can move to another block today
            _assign(ex, ex_in, EXERCISE_FIELDS)
            ex.target_weight_kg = (
                to_kg(ex_in.target_weight, ex_in.target_weight_unit)
                if ex_in.target_weight is not None
                else None
            )
            ex.replaces_session_exercise_id = None  # set below; it may not exist yet
        db.flush()
    for block_in in body.blocks:
        for ex_in in block_in.exercises:
            db.get(
                SessionExercise, ex_in.id
            ).replaces_session_exercise_id = ex_in.replaces_session_exercise_id
            for set_in in ex_in.sets:
                log = _upsert(db, SetLog, set_in.id, existing)
                log.session_exercise_id = ex_in.id
                _assign(log, set_in, SET_FIELDS)
                log.weight_kg = (
                    to_kg(set_in.weight, set_in.weight_unit) if set_in.weight is not None else None
                )
    session.resume_session_exercise_id = body.resume_session_exercise_id
    db.flush()
    return session


def _check_exercises(db: DbSession, user: User, body: schemas.SessionIn) -> None:
    ids = {ex.exercise_id for b in body.blocks for ex in b.exercises}
    visible = set(
        db.scalars(
            select(Exercise.id).where(
                Exercise.id.in_(ids),
                (Exercise.user_id.is_(None)) | (Exercise.user_id == user.id),
            )
        )
    )
    if ids - visible:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, f"Unknown exercise {next(iter(ids - visible))}"
        )
    exercises = [ex for b in body.blocks for ex in b.exercises]
    bands.check_owned(
        db,
        user,
        kind_ids=[ex.band_kind_id for ex in exercises],
        band_ids=[ex.target_band_id for ex in exercises]
        + [s.band_id for ex in exercises for s in ex.sets],
    )
    in_session = {ex.id for b in body.blocks for ex in b.exercises}
    refs = {body.resume_session_exercise_id} | {
        ex.replaces_session_exercise_id for b in body.blocks for ex in b.exercises
    }
    if (refs - {None}) - in_session:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "resume and replaces must point at exercises in this session",
        )


def _existing_rows(db: DbSession, session_id: uuid.UUID) -> dict[type, dict[uuid.UUID, Any]]:
    """This session's live rows, by ID."""
    blocks = db.scalars(
        select(SessionBlock).where(
            SessionBlock.session_id == session_id, SessionBlock.deleted_at.is_(None)
        )
    ).all()
    exercises = db.scalars(
        select(SessionExercise).where(
            SessionExercise.session_block_id.in_([b.id for b in blocks]),
            SessionExercise.deleted_at.is_(None),
        )
    ).all()
    sets = db.scalars(
        select(SetLog).where(
            SetLog.session_exercise_id.in_([e.id for e in exercises]),
            SetLog.deleted_at.is_(None),
        )
    ).all()
    return {
        SessionBlock: {b.id: b for b in blocks},
        SessionExercise: {e.id: e for e in exercises},
        SetLog: {s.id: s for s in sets},
    }


def _ids_in(body: schemas.SessionIn) -> dict[type, set[uuid.UUID]]:
    return {
        SessionBlock: {b.id for b in body.blocks},
        SessionExercise: {e.id for b in body.blocks for e in b.exercises},
        SetLog: {s.id for b in body.blocks for e in b.exercises for s in e.sets},
    }


def _upsert(db: DbSession, model: type, row_id: uuid.UUID, existing: dict, **new_fields: Any):
    """The session's row with this ID, or a new one. An ID used elsewhere is a conflict."""
    row = existing[model].get(row_id)
    if row is not None:
        return row
    if db.get(model, row_id) is not None:
        raise _Conflict(f"ID {row_id} is already in use")
    row = model(id=row_id, **new_fields)
    db.add(row)
    return row


def _assign(row: Any, body: Any, fields: tuple[str, ...]) -> None:
    for f in fields:
        value = getattr(body, f)
        if getattr(row, f) != value:
            setattr(row, f, value)


# Reading


def get_session(db: DbSession, user: User, session_id: uuid.UUID) -> Session:
    session = db.scalar(
        select(Session).where(
            Session.id == session_id, Session.user_id == user.id, Session.deleted_at.is_(None)
        )
    )
    if session is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Session not found")
    return session


def session_out(db: DbSession, session: Session) -> schemas.SessionOut:
    rows = _existing_rows(db, session.id)
    names = dict(
        db.execute(
            select(Exercise.id, Exercise.name).where(
                Exercise.id.in_({e.exercise_id for e in rows[SessionExercise].values()})
            )
        ).all()
    )
    sets_by_exercise: dict[uuid.UUID, list[SetLog]] = {}
    for log in rows[SetLog].values():
        sets_by_exercise.setdefault(log.session_exercise_id, []).append(log)
    exercises_by_block: dict[uuid.UUID, list[SessionExercise]] = {}
    for ex in rows[SessionExercise].values():
        exercises_by_block.setdefault(ex.session_block_id, []).append(ex)

    def ordered(items, *keys):
        return sorted(items, key=lambda r: tuple(getattr(r, k) for k in keys))

    return schemas.SessionOut.model_validate(
        {
            "id": session.id,
            "resume_session_exercise_id": session.resume_session_exercise_id,
            **{f: getattr(session, f) for f in SESSION_FIELDS},
            "blocks": [
                {
                    "id": b.id,
                    **{f: getattr(b, f) for f in BLOCK_FIELDS},
                    "exercises": [
                        {
                            "id": e.id,
                            "exercise_name": names[e.exercise_id],
                            **{f: getattr(e, f) for f in EXERCISE_FIELDS},
                            "target_weight": _shown(e.target_weight_kg, e.target_weight_unit),
                            "sets": [
                                {
                                    "id": s.id,
                                    **{f: getattr(s, f) for f in SET_FIELDS},
                                    "weight": _shown(s.weight_kg, s.weight_unit),
                                    "weight_kg": s.weight_kg,
                                }
                                for s in ordered(
                                    sets_by_exercise.get(e.id, []), "completed_at", "round"
                                )
                            ],
                        }
                        for e in ordered(exercises_by_block.get(b.id, []), "position", "created_at")
                    ],
                }
                for b in ordered(rows[SessionBlock].values(), "position", "created_at")
            ],
        }
    )
