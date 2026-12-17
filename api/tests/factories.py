"""Minimal valid rows for database tests. Each helper adds the row and flushes it."""

from datetime import UTC, datetime
from typing import Any

import psycopg
import pytest
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import (
    Block,
    BlockExercise,
    Exercise,
    Session,
    SessionBlock,
    SessionExercise,
    User,
    Workout,
)
from deadbug_api.models.enums import BlockFlow, ExerciseSource, Sides

NOW = datetime.now(UTC)


def add[T](db: DbSession, row: T) -> T:
    db.add(row)
    db.flush()
    return row


def assert_rejected(db: DbSession, rule: str, *rows: Any) -> None:
    """Saving the rows breaks the named database rule (constraint or unique index).

    The test's session stays usable afterwards.
    """
    with pytest.raises(IntegrityError) as caught, db.begin_nested():
        db.add_all(rows)
        db.flush()
    orig = caught.value.orig
    assert isinstance(orig, psycopg.Error)
    assert orig.diag.constraint_name == rule


def user(db: DbSession, id: str = "user-1") -> User:
    return add(db, User(id=id))


def custom_exercise(db: DbSession, owner: User, name: str = "Bird dog", **kw: Any) -> Exercise:
    return add(db, Exercise(user_id=owner.id, name=name, source=ExerciseSource.custom, **kw))


def builtin_exercise(db: DbSession, name: str = "Dead bug", ref: str = "Dead_Bug") -> Exercise:
    return add(db, Exercise(name=name, source=ExerciseSource.free_exercise_db, source_ref=ref))


def workout(db: DbSession, owner: User, name: str = "PT routine", **kw: Any) -> Workout:
    return add(db, Workout(user_id=owner.id, name=name, **kw))


def block(db: DbSession, owner: User, name: str = "Static stretching", **kw: Any) -> Block:
    return add(db, Block(user_id=owner.id, name=name, flow=BlockFlow.circuit, **kw))


def block_exercise(db: DbSession, blk: Block, ex: Exercise, position: int) -> BlockExercise:
    return add(db, BlockExercise(block_id=blk.id, exercise_id=ex.id, position=position))


def session(db: DbSession, owner: User, **kw: Any) -> Session:
    return add(db, Session(user_id=owner.id, name="PT routine", **kw))


def session_block(db: DbSession, sess: Session, position: int = 0) -> SessionBlock:
    return add(
        db,
        SessionBlock(
            session_id=sess.id,
            position=position,
            name="Static stretching",
            flow=BlockFlow.circuit,
            rounds=2,
            rest_between_rounds_s=60,
            rest_after_block_s=90,
        ),
    )


def session_exercise(
    db: DbSession, sblock: SessionBlock, ex: Exercise, position: int = 0, **kw: Any
) -> SessionExercise:
    kw.setdefault("sides", Sides.both_together)
    return add(
        db,
        SessionExercise(
            session_block_id=sblock.id,
            exercise_id=ex.id,
            position=position,
            lead_in_s=5,
            switch_sides_s=5,
            rest_after_exercise_s=30,
            **kw,
        ),
    )
