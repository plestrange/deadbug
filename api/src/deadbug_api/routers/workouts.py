"""Workout plans and the blocks they're built from. Both are versioned; see plans.py."""

import uuid

from fastapi import APIRouter, HTTPException, Response, status
from sqlalchemy import func, select

from deadbug_api import plans, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Block, Workout

workouts = APIRouter(prefix="/workouts", tags=["workouts"])
blocks = APIRouter(prefix="/blocks", tags=["blocks"])


def _current_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> Workout:
    workout = plans.get_workout(db, user, workout_id)
    if not workout.is_current:
        raise plans.StaleVersion("workout")
    return workout


@workouts.get("")
def list_workouts(
    db: Db, user: CurrentUser, include_archived: bool = False
) -> list[schemas.WorkoutSummary]:
    query = (
        select(Workout)
        .where(Workout.user_id == user.id, Workout.is_current, Workout.deleted_at.is_(None))
        .order_by(func.lower(Workout.name), Workout.id)
    )
    if not include_archived:
        query = query.where(Workout.archived_at.is_(None))
    return [schemas.WorkoutSummary.model_validate(w) for w in db.scalars(query)]


@workouts.get("/{workout_id}")
def get_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.WorkoutOut:
    """Any version, current or not, e.g. the exact version a past session used."""
    return plans.workout_out(db, plans.get_workout(db, user, workout_id))


@workouts.post("", status_code=status.HTTP_201_CREATED)
def create_workout(db: Db, user: CurrentUser, body: schemas.WorkoutIn) -> schemas.WorkoutOut:
    return plans.workout_out(db, plans.save_workout(db, user, body))


@workouts.put("/{workout_id}")
def save_workout(
    db: Db, user: CurrentUser, workout_id: uuid.UUID, body: schemas.WorkoutIn
) -> schemas.WorkoutOut:
    """Save an edited workout, including blocks edited inside it, as a new version.

    `workout_id` is the version you opened. If it's no longer current, nothing is saved
    and the response is 409. Use the returned id for the next save.
    """
    old = _current_workout(db, user, workout_id)
    return plans.workout_out(db, plans.save_workout(db, user, body, replaces=old))


@workouts.post("/{workout_id}/archive")
def archive_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.WorkoutOut:
    workout = _current_workout(db, user, workout_id)
    workout.archived_at = func.now()
    db.commit()
    return plans.workout_out(db, workout)


@workouts.post("/{workout_id}/unarchive")
def unarchive_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.WorkoutOut:
    workout = _current_workout(db, user, workout_id)
    workout.archived_at = None
    db.commit()
    return plans.workout_out(db, workout)


@workouts.delete("/{workout_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> Response:
    """Soft delete. Past sessions keep the versions they used."""
    workout = _current_workout(db, user, workout_id)
    workout.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@blocks.get("")
def list_blocks(db: Db, user: CurrentUser) -> list[schemas.BlockOut]:
    query = (
        select(Block)
        .where(
            Block.user_id == user.id,
            Block.is_current,
            Block.archived_at.is_(None),
            Block.deleted_at.is_(None),
        )
        .order_by(func.lower(Block.name), Block.id)
    )
    return [plans.block_out(db, b) for b in db.scalars(query)]


@blocks.get("/{block_id}")
def get_block(db: Db, user: CurrentUser, block_id: uuid.UUID) -> schemas.BlockOut:
    return plans.block_out(db, plans.get_block(db, user, block_id))


@blocks.post("", status_code=status.HTTP_201_CREATED)
def create_block(db: Db, user: CurrentUser, body: schemas.BlockIn) -> schemas.BlockOut:
    """A new block, or with id + fork, an independent copy of an existing one."""
    if body.id is not None and not body.fork:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "To change a block, PUT /blocks/{id}"
        )
    return plans.block_out(db, plans.save_block(db, user, body))


@blocks.put("/{block_id}")
def save_block(
    db: Db, user: CurrentUser, block_id: uuid.UUID, body: schemas.BlockIn
) -> schemas.BlockOut:
    """Save an edited block as a new version, and update every workout that uses it."""
    body = body.model_copy(update={"id": block_id, "fork": False})
    return plans.block_out(db, plans.save_block(db, user, body))


@blocks.delete("/{block_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_block(db: Db, user: CurrentUser, block_id: uuid.UUID) -> Response:
    """Soft delete a block no workout uses. Past sessions keep their own copies.

    A block in a workout, archived ones included, is refused with 409 naming them:
    take it out of those workouts first.
    """
    block = plans.get_block(db, user, block_id)
    if not block.is_current:
        raise plans.StaleVersion("block")
    using = plans.workouts_using(db, [block.id])
    if using:
        names = ", ".join(
            f"{w.name} (archived)" if w.archived_at is not None else w.name for w in using
        )
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            f"{block.name} is in {names}. Take it out of "
            f"{'that workout' if len(using) == 1 else 'those workouts'} first.",
        )
    block.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
