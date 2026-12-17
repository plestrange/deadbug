"""Sessions: workouts as performed.

The phone owns a session. It starts one offline by copying a cached session template (a
workout version with every timer setting resolved) and uploads the whole session as a
snapshot whenever it changes. Saving a snapshot is idempotent: rows are matched on the
IDs the phone generated, rows missing from the snapshot are soft-deleted, and the same
snapshot saved twice changes nothing.
"""

import uuid
from typing import Any

import psycopg
from fastapi import HTTPException, status
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DbSession

from deadbug_api import bands, plans, resistance, schemas
from deadbug_api.models import (
    Block,
    BlockExercise,
    Exercise,
    Session,
    SessionBlock,
    SessionExercise,
    SetLog,
    User,
    Workout,
    WorkoutBlock,
)
from deadbug_api.models.enums import BlockFlow, SessionStatus
from deadbug_api.units import from_kg_or_none, to_kg_or_none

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
    lasts = resistance.last_sets(db, user)
    blocks: list[dict[str, Any]] = []
    for position, placement in enumerate(placements):
        block = db.get_one(Block, placement.block_id)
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
                "name": block.name[: schemas.NAME_MAX],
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
                    _template_exercise(db, be, exercise, i, block, user)
                    for i, (be, exercise) in enumerate(rows)
                ],
            }
        )
    for template_block in blocks:
        for exercise in template_block["exercises"]:
            # Cut to the session limits: the phone copies this into a session, and text
            # saved before the limits existed would otherwise get that session refused.
            if exercise["notes"]:
                exercise["notes"] = exercise["notes"][: schemas.TEXT_MAX]
            mine = lasts.get(exercise["exercise_id"], {})
            exercise["lasts"] = mine
            exercise["last"] = mine.get(exercise["resistance"] or "")
    return schemas.SessionTemplate.model_validate(
        {
            "workout_id": workout.id,
            "name": workout.name[: schemas.NAME_MAX],
            "default_weight_unit": user.default_weight_unit,
            "default_lead_in_s": user.default_lead_in_s,
            "default_switch_sides_s": user.default_switch_sides_s,
            "default_rest_after_exercise_s": user.default_rest_after_exercise_s,
            "blocks": blocks,
        }
    )


def _template_exercise(
    db: DbSession,
    be: BlockExercise,
    named: Exercise,
    position: int,
    block: Block,
    user: User,
) -> dict[str, Any]:
    exercise = resistance.shown(db, named)
    entry = plans.entry_fields(be, named, exercise)
    # The exercise's set of bands now, in case it changed since the workout was saved.
    band_kind_id = plans.entry_band_kind(db, entry, exercise)
    tracks_band = entry["tracks_band"] and (
        band_kind_id is not None or entry["resistance"] is not None
    )
    return {
        "source_block_exercise_id": be.id,
        "exercise_id": exercise.id,
        "exercise_name": exercise.name,
        "resistance": entry["resistance"],
        "resistances": exercise.resistances,
        "tracks_weight": entry["tracks_weight"],
        "tracks_band": tracks_band,
        # With a choice of resistances, it's there for switching to a band.
        "band_kind_id": band_kind_id if tracks_band or exercise.resistances else None,
        "target_band_id": entry["target_band_id"] if tracks_band else None,
        "position": position,
        **{
            f: getattr(be, f)
            for f in (
                "tracks_reps",
                "tracks_duration",
                "tracks_distance",
                "target_reps",
                "target_reps_max",
                "target_duration_s",
                "target_weight_unit",
                "sides",
                "notes",
            )
        },
        "target_weight": from_kg_or_none(be.target_weight_kg, be.target_weight_unit),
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
    "resistance",
    "sides",
    "lead_in_s",
    "switch_sides_s",
    "rest_after_exercise_s",
    "first_round",
    "notes",
    "status",
    "replaces_session_exercise_id",
)
SET_FIELDS = (
    "round",
    "side",
    "reps",
    "duration_s",
    "weight_unit",
    "band_id",
    "resistance",
    "completed_at",
)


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
        if (
            isinstance(exc.orig, psycopg.Error)
            and exc.orig.diag.constraint_name == "uq_set_logs_session_exercise_id_round_side"
        ):
            raise _Conflict("Two sets are logged for the same round and side") from exc
        raise
    except Exception:
        db.rollback()
        raise
    return session


def _stale(session: Session, body: schemas.SessionIn) -> bool:
    """Whether a save would overwrite what another device saved since this one last
    heard. A repeat of a device's own save is never stale."""
    if body.base_revision is not None:
        return body.base_revision != session.revision and (
            body.device_id is None or body.device_id != session.device_id
        )
    # No base revision: this device never heard back about the session, e.g. its first
    # upload's answer was lost. If another device saved it last, that save is newer than
    # anything this one has. Apps from before revisions send no device either: taken.
    return (
        body.device_id is not None
        and session.device_id is not None
        and body.device_id != session.device_id
    )


def _save(db: DbSession, user: User, session_id: uuid.UUID, body: schemas.SessionIn) -> Session:
    # One save per user at a time, until commit: two saves of one session at once (phone
    # and web, or a retry while the first is still running) take turns, so the second
    # sees the first's revision and sets rather than both rewriting them and colliding.
    # The user's row rather than the session's, so a first save (no session row yet) is
    # covered too, and saves of two sessions can't deadlock over the pause below, which
    # touches the user's other sessions.
    db.execute(select(User.id).where(User.id == user.id).with_for_update())
    session = db.get(Session, session_id)
    if session is not None and (session.user_id != user.id or session.deleted_at is not None):
        raise _Conflict("This session ID is already in use")
    if session is not None and _stale(session, body):
        raise HTTPException(
            status.HTTP_412_PRECONDITION_FAILED, "This workout was changed on another device"
        )
    if body.workout_id is not None:
        _check_workout(db, user, body.workout_id)
    _check_exercises(db, user, body)

    # Starting a workout pauses whichever one was running. A new revision, so other
    # devices' pulls take the paused copy. The device that saved it last is kept, so
    # that device's own upload of it, maybe paused there too, isn't refused as stale.
    if body.status == SessionStatus.in_progress:
        db.execute(
            update(Session)
            .where(
                Session.user_id == user.id,
                Session.id != session_id,
                Session.status == SessionStatus.in_progress,
                Session.deleted_at.is_(None),
            )
            .values(
                status=SessionStatus.paused,
                revision=func.coalesce(Session.revision, 0) + 1,
                updated_at=func.now(),
            )
        )
    if session is None:
        session = Session(id=session_id, user_id=user.id)
        db.add(session)
    for f in SESSION_FIELDS:
        setattr(session, f, getattr(body, f))
    session.revision = (session.revision or 0) + 1
    session.device_id = body.device_id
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
            ex.target_weight_kg = to_kg_or_none(ex_in.target_weight, ex_in.target_weight_unit)
            if ex.resistance is None:
                ex.resistance = _planned_resistance(db, ex_in)
            ex.replaces_session_exercise_id = None  # set below; it may not exist yet
        db.flush()
    for block_in in body.blocks:
        for ex_in in block_in.exercises:
            db.get_one(
                SessionExercise, ex_in.id
            ).replaces_session_exercise_id = ex_in.replaces_session_exercise_id
            for set_in in ex_in.sets:
                log = _upsert(db, SetLog, set_in.id, existing)
                log.session_exercise_id = ex_in.id
                _assign(log, set_in, SET_FIELDS)
                log.weight_kg = to_kg_or_none(set_in.weight, set_in.weight_unit)
    session.resume_session_exercise_id = body.resume_session_exercise_id
    db.flush()
    return session


def _check_workout(db: DbSession, user: User, workout_id: uuid.UUID) -> None:
    """Any version of one of your workouts, deleted ones included: a session started
    before its workout was deleted, or logged from the phone's copy of it, still saves."""
    workout = db.get(Workout, workout_id)
    if workout is None or workout.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Workout not found")


def _planned_resistance(db: DbSession, ex: schemas.SessionExerciseIn) -> str | None:
    """What the workout says, for an app from before resistances."""
    be = ex.source_block_exercise_id and db.get(BlockExercise, ex.source_block_exercise_id)
    if not be:
        return None
    named = db.get_one(Exercise, be.exercise_id)
    planned = resistance.shown(db, named)
    if planned.id != ex.exercise_id:
        return None  # it has its own, or was swapped
    return plans.entry_fields(be, named, planned)["resistance"]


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
    _check_sources(db, user, body)
    in_session = {ex.id for b in body.blocks for ex in b.exercises}
    refs = {body.resume_session_exercise_id} | {
        ex.replaces_session_exercise_id for b in body.blocks for ex in b.exercises
    }
    if (refs - {None}) - in_session:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "resume and replaces must point at exercises in this session",
        )


def _check_sources(db: DbSession, user: User, body: schemas.SessionIn) -> None:
    """The blocks and block entries a session was copied from are yours: any version,
    deleted ones included, as for its workout."""
    block_ids = {b.source_block_id for b in body.blocks} - {None}
    mine = set(
        db.scalars(select(Block.id).where(Block.id.in_(block_ids), Block.user_id == user.id))
    )
    if block_ids - mine:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, f"Unknown block {next(iter(block_ids - mine))}"
        )
    entry_ids = {ex.source_block_exercise_id for b in body.blocks for ex in b.exercises} - {None}
    mine = set(
        db.scalars(
            select(BlockExercise.id)
            .join(Block, Block.id == BlockExercise.block_id)
            .where(BlockExercise.id.in_(entry_ids), Block.user_id == user.id)
        )
    )
    if entry_ids - mine:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            f"Unknown block exercise {next(iter(entry_ids - mine))}",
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
    named = {
        e.id: e
        for e in db.scalars(
            select(Exercise).where(
                Exercise.id.in_({e.exercise_id for e in rows[SessionExercise].values()})
            )
        )
    }
    shown = {id: resistance.shown(db, e) for id, e in named.items()}
    done_with = dict(
        db.execute(
            select(SetLog.id, resistance.of_set())
            .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
            .join(Exercise, Exercise.id == SessionExercise.exercise_id)
            .where(SetLog.id.in_(list(rows[SetLog])))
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
            "revision": session.revision,
            "resume_session_exercise_id": session.resume_session_exercise_id,
            **{f: getattr(session, f) for f in SESSION_FIELDS},
            "blocks": [
                {
                    "id": b.id,
                    **{f: getattr(b, f) for f in BLOCK_FIELDS},
                    "exercises": [
                        {
                            "id": e.id,
                            "exercise_name": shown[e.exercise_id].name,
                            "resistances": shown[e.exercise_id].resistances,
                            **{f: getattr(e, f) for f in EXERCISE_FIELDS},
                            "resistance": resistance.in_use(
                                named[e.exercise_id],
                                e.resistance,
                                weight=e.tracks_weight,
                                band=e.tracks_band,
                            ),
                            "target_weight": from_kg_or_none(
                                e.target_weight_kg, e.target_weight_unit
                            ),
                            "sets": [
                                {
                                    "id": s.id,
                                    **{f: getattr(s, f) for f in SET_FIELDS},
                                    "resistance": done_with[s.id],
                                    "weight": from_kg_or_none(s.weight_kg, s.weight_unit),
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


def session_resume(db: DbSession, user: User, session: Session) -> schemas.SessionResume:
    """The session plus what its template brought: timer defaults, and last time for each
    exercise from before this session, so the hints don't count its own sets."""
    out = session_out(db, session).model_dump()
    lasts = resistance.last_sets(db, user, excluding=session.id)
    for block in out["blocks"]:
        for exercise in block["exercises"]:
            mine = lasts.get(exercise["exercise_id"], {})
            exercise["lasts"] = mine
            exercise["last"] = mine.get(exercise["resistance"] or "")
    return schemas.SessionResume.model_validate(
        {
            **out,
            "revision": session.revision,
            "default_weight_unit": user.default_weight_unit,
            "default_lead_in_s": user.default_lead_in_s,
            "default_switch_sides_s": user.default_switch_sides_s,
            "default_rest_after_exercise_s": user.default_rest_after_exercise_s,
        }
    )
