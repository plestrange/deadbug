"""Workouts as performed: starting, logging and history."""

import uuid

from fastapi import APIRouter, Query, Response, status
from sqlalchemy import Text, case, func, select

from deadbug_api import paging, schemas, sessions
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Session, SessionBlock, SessionExercise, SetLog
from deadbug_api.models.enums import SessionExerciseStatus, SessionStatus, Sides

router = APIRouter(tags=["sessions"])

SUMMARY_FIELDS = ("id", "workout_id", "name", "status", "started_at", "ended_at", "revision")


@router.get("/workouts/{workout_id}/session-template")
def session_template(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.SessionTemplate:
    """The workout version ready to run, with every timer setting resolved to a number.

    The phone caches this and copies it into a new session, so a workout can start
    without signal. Fetch it again after the workout or the account defaults change.
    """
    return sessions.session_template(db, user, workout_id)


@router.get("/sessions")
def list_sessions(
    db: Db,
    user: CurrentUser,
    limit: int = Query(50, ge=1),
    finished: bool | None = None,
    after: uuid.UUID | None = None,
) -> list[schemas.SessionSummary]:
    """Your sessions, newest first, at most 500 at a time. finished=true leaves out running
    and paused ones. For the next page, pass the last one's id as after."""
    unfinished = [SessionStatus.in_progress, SessionStatus.paused]
    page = select(Session.id).where(Session.user_id == user.id, Session.deleted_at.is_(None))
    if finished is True:
        page = page.where(Session.status.not_in(unfinished))
    elif finished is False:
        page = page.where(Session.status.in_(unfinished))
    if after is not None:
        page = page.where(paging.after(db, Session, user.id, after))
    # The page's sessions first, so the counts below read only their sets.
    ids = page.order_by(Session.started_at.desc(), Session.id).limit(min(limit, 500)).cte("page")
    in_page = select(ids.c.id)

    # Each round of an exercise with every side logged: how much of the plan was done.
    sides_logged = (
        select(
            SetLog.session_exercise_id,
            SetLog.round,
            func.count(func.distinct(func.coalesce(SetLog.side.cast(Text), ""))).label("sides"),
        )
        .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .where(SetLog.deleted_at.is_(None), SessionBlock.session_id.in_(in_page))
        .group_by(SetLog.session_exercise_id, SetLog.round)
        .subquery()
    )
    rounds_done = (
        select(
            sides_logged.c.session_exercise_id,
            func.count().label("rounds"),
        )
        .join(SessionExercise, SessionExercise.id == sides_logged.c.session_exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .where(
            sides_logged.c.round.between(SessionExercise.first_round, SessionBlock.rounds),
            sides_logged.c.sides >= case((SessionExercise.sides == Sides.each_side, 2), else_=1),
        )
        .group_by(sides_logged.c.session_exercise_id)
        .subquery()
    )
    exercises = (
        select(
            SessionBlock.session_id,
            func.count().label("exercise_count"),
            func.count()
            .filter(SessionExercise.status == SessionExerciseStatus.done)
            .label("exercises_done"),
            func.sum(func.greatest(SessionBlock.rounds - SessionExercise.first_round + 1, 0)).label(
                "rounds_planned"
            ),
            func.sum(func.coalesce(rounds_done.c.rounds, 0)).label("rounds_done"),
            func.bool_or(SessionExercise.tracks_distance).label("cardio"),
        )
        .join(SessionExercise, SessionExercise.session_block_id == SessionBlock.id)
        .outerjoin(rounds_done, rounds_done.c.session_exercise_id == SessionExercise.id)
        .where(
            SessionBlock.session_id.in_(in_page),
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SessionExercise.status != SessionExerciseStatus.swapped_out,
        )
        .group_by(SessionBlock.session_id)
        .subquery()
    )
    query = (
        select(
            Session,
            func.coalesce(exercises.c.exercise_count, 0),
            func.coalesce(exercises.c.exercises_done, 0),
            func.coalesce(exercises.c.rounds_planned, 0),
            func.coalesce(exercises.c.rounds_done, 0),
            func.coalesce(exercises.c.cardio, False),
        )
        .join(ids, ids.c.id == Session.id)
        .outerjoin(exercises, exercises.c.session_id == Session.id)
        .order_by(Session.started_at.desc(), Session.id)
    )
    return [
        schemas.SessionSummary.model_validate(
            {
                **{f: getattr(s, f) for f in SUMMARY_FIELDS},
                "exercise_count": count,
                "exercises_done": done,
                "rounds_planned": planned,
                "rounds_done": rounds,
                "cardio": cardio,
            }
        )
        for s, count, done, planned, rounds, cardio in db.execute(query)
    ]


@router.get("/sessions/{session_id}")
def get_session(db: Db, user: CurrentUser, session_id: uuid.UUID) -> schemas.SessionOut:
    return sessions.session_out(db, sessions.get_session(db, user, session_id))


@router.get("/sessions/{session_id}/resume")
def resume_session(db: Db, user: CurrentUser, session_id: uuid.UUID) -> schemas.SessionResume:
    """The session with what a device needs to carry on with it, as if it had started it."""
    return sessions.session_resume(db, user, sessions.get_session(db, user, session_id))


@router.put("/sessions/{session_id}")
def save_session(
    db: Db, user: CurrentUser, session_id: uuid.UUID, body: schemas.SessionIn
) -> schemas.SessionOut:
    """Create or update a session from the phone's whole snapshot.

    Safe to repeat: the same snapshot saved twice changes nothing. Rows left out of the
    snapshot are deleted. Saving a session as in_progress pauses any other running one.
    A save from a device that hasn't seen another device's later save is refused with
    412: with base_revision, when that isn't the latest; without one, when another
    device saved last (e.g. this device's first upload reached the server but the
    answer was lost).
    """
    return sessions.session_out(db, sessions.save_session(db, user, session_id, body))


@router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_session(db: Db, user: CurrentUser, session_id: uuid.UUID) -> Response:
    session = sessions.get_session(db, user, session_id)
    session.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
