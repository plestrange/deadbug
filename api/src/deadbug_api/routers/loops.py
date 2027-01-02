"""Your running loops: routes you run again and again."""

import uuid
from collections.abc import Iterator
from contextlib import contextmanager

import psycopg
from fastapi import APIRouter, HTTPException, Response, status
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import IntegrityError

from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Loop

router = APIRouter(prefix="/loops", tags=["loops"])


def _loop(db: Db, user: CurrentUser, loop_id: uuid.UUID) -> Loop:
    loop = db.scalar(
        select(Loop).where(Loop.id == loop_id, Loop.user_id == user.id, Loop.deleted_at.is_(None))
    )
    if loop is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Loop not found")
    return loop


@contextmanager
def _unique_name(db: Db, user: CurrentUser, name: str | None) -> Iterator[None]:
    """Turns a clash with another loop's name into a 409 that names that loop. The database
    finds the clash, so two requests at once can't both get through."""
    user_id = user.id
    try:
        with db.begin_nested():
            yield
    except IntegrityError as exc:
        orig = exc.orig
        if (
            not isinstance(orig, psycopg.Error)
            or orig.diag.constraint_name != "uq_loops_user_id_name"
        ):
            raise
        taken = db.scalar(
            select(Loop.name).where(
                Loop.user_id == user_id,
                Loop.deleted_at.is_(None),
                func.lower(Loop.name) == func.lower(name),
            )
        )
        raise HTTPException(
            status.HTTP_409_CONFLICT, f"You already have a loop called “{taken or name}”"
        ) from exc


@router.get("")
def list_loops(db: Db, user: CurrentUser) -> list[schemas.LoopOut]:
    """Your loops, A to Z."""
    return [
        schemas.LoopOut.model_validate(loop)
        for loop in db.scalars(
            select(Loop)
            .where(Loop.user_id == user.id, Loop.deleted_at.is_(None))
            .order_by(func.lower(Loop.name), Loop.id)
        )
    ]


@router.post("", status_code=status.HTTP_201_CREATED)
def add_loop(db: Db, user: CurrentUser, body: schemas.LoopIn) -> schemas.LoopOut:
    """A new loop. Safe to repeat: the same id again returns the loop as it is."""
    with _unique_name(db, user, body.name):
        db.execute(
            insert(Loop)
            .values(user_id=user.id, **body.model_dump())
            .on_conflict_do_nothing(index_elements=[Loop.id])
        )
    loop = _loop(db, user, body.id)  # not found if the id is someone else's, or removed
    db.commit()
    return schemas.LoopOut.model_validate(loop)


@router.patch("/{loop_id}")
def update_loop(
    db: Db, user: CurrentUser, loop_id: uuid.UUID, body: schemas.LoopUpdate
) -> schemas.LoopOut:
    """Rename a loop, or correct its distance."""
    loop = _loop(db, user, loop_id)
    with _unique_name(db, user, body.name):
        for key, value in body.model_dump(exclude_unset=True).items():
            setattr(loop, key, value)
    db.commit()
    return schemas.LoopOut.model_validate(loop)


@router.delete("/{loop_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_loop(db: Db, user: CurrentUser, loop_id: uuid.UUID) -> Response:
    """Take a loop off your list. It's kept, out of sight."""
    _loop(db, user, loop_id).deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
