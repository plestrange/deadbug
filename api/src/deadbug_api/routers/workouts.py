"""Workout plans, the blocks they're built from, and the folders that group both in
their lists. Workouts and blocks are versioned; see plans.py."""

import uuid

from fastapi import APIRouter, HTTPException, Response, status
from sqlalchemy import func, select, true, update

from deadbug_api import plans, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Block, Folder, Workout

workouts = APIRouter(prefix="/workouts", tags=["workouts"])
blocks = APIRouter(prefix="/blocks", tags=["blocks"])
folders = APIRouter(prefix="/folders", tags=["folders"])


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


@workouts.put("/{workout_id}/folder")
def move_workout(
    db: Db, user: CurrentUser, workout_id: uuid.UUID, body: schemas.FolderMove
) -> schemas.WorkoutOut:
    """List it in another folder, or none. Not a change to the plan: no new version."""
    workout = _current_workout(db, user, workout_id)
    left = workout.folder_id
    workout.folder_id = plans.check_folder(db, user, body.folder_id)
    plans.drop_empty_folders(db, user, [left])
    db.commit()
    db.refresh(workout)
    return plans.workout_out(db, workout)


@workouts.delete("/{workout_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_workout(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> Response:
    """Soft delete. Past sessions keep the versions they used."""
    workout = _current_workout(db, user, workout_id)
    workout.deleted_at = func.now()
    plans.drop_empty_folders(db, user, [workout.folder_id])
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


@blocks.put("/{block_id}/folder")
def move_block(
    db: Db, user: CurrentUser, block_id: uuid.UUID, body: schemas.FolderMove
) -> schemas.BlockOut:
    """List it in another folder, or none. Not a change to the block: no new version."""
    block = plans.get_block(db, user, block_id)
    if not block.is_current:
        raise plans.StaleVersion("block")
    left = block.folder_id
    block.folder_id = plans.check_folder(db, user, body.folder_id)
    plans.drop_empty_folders(db, user, [left])
    db.commit()
    db.refresh(block)
    return plans.block_out(db, block)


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
    plans.drop_empty_folders(db, user, [block.folder_id])
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


# Folders


def _folder(db: Db, user: CurrentUser, folder_id: uuid.UUID) -> Folder:
    folder = db.get(Folder, folder_id)
    if folder is None or folder.user_id != user.id or folder.deleted_at is not None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Folder not found")
    return folder


def _name_free(db: Db, user: CurrentUser, name: str, other_than: uuid.UUID | None = None) -> None:
    taken = db.scalar(
        select(Folder.id).where(
            Folder.user_id == user.id,
            Folder.deleted_at.is_(None),
            func.lower(Folder.name) == name.lower(),
            Folder.id != other_than if other_than else true(),
        )
    )
    if taken is not None:
        raise HTTPException(status.HTTP_409_CONFLICT, f"You already have a folder called {name}")


@folders.get("")
def list_folders(db: Db, user: CurrentUser) -> list[schemas.FolderOut]:
    """Your folders, A to Z."""
    return [
        schemas.FolderOut.model_validate(f)
        for f in db.scalars(
            select(Folder)
            .where(Folder.user_id == user.id, Folder.deleted_at.is_(None))
            .order_by(func.lower(Folder.name), Folder.id)
        )
    ]


@folders.post("", status_code=status.HTTP_201_CREATED)
def create_folder(db: Db, user: CurrentUser, body: schemas.FolderIn) -> schemas.FolderOut:
    """A new folder, to put something in. A folder is removed when the last thing in it
    moves out or is deleted."""
    _name_free(db, user, body.name)
    folder = Folder(user_id=user.id, name=body.name)
    db.add(folder)
    db.commit()
    return schemas.FolderOut.model_validate(folder)


@folders.patch("/{folder_id}")
def rename_folder(
    db: Db, user: CurrentUser, folder_id: uuid.UUID, body: schemas.FolderIn
) -> schemas.FolderOut:
    folder = _folder(db, user, folder_id)
    _name_free(db, user, body.name, other_than=folder.id)
    folder.name = body.name
    db.commit()
    return schemas.FolderOut.model_validate(folder)


@folders.delete("/{folder_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_folder(db: Db, user: CurrentUser, folder_id: uuid.UUID) -> Response:
    """Delete the folder only: what was in it is listed under no folder."""
    folder = _folder(db, user, folder_id)
    for model in (Workout, Block):
        db.execute(
            update(model)
            .where(model.folder_id == folder.id)
            .values(folder_id=None)
            .execution_options(synchronize_session=False)
        )
    folder.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
