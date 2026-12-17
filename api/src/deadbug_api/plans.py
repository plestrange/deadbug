"""Saving and loading versioned workout plans.

A version never changes. Saving writes a new version and points the old one at it. A block is
shared between workouts, and each workout pins one block version, so saving a changed block
also writes a new version of every other current workout that uses it. Everything happens in
one transaction, and the save is rejected if any version it replaces is no longer current.
See docs/data-model.md, "Conventions" and "Constraints and indexes".
"""

import uuid
from collections.abc import Iterable, Sequence
from collections.abc import Set as AbstractSet
from typing import Any, cast

from fastapi import HTTPException, status
from sqlalchemy import CursorResult, func, or_, select, update
from sqlalchemy.orm import Session

from deadbug_api import bands, resistance, schemas
from deadbug_api.models import (
    Band,
    Block,
    BlockExercise,
    Exercise,
    Folder,
    User,
    Workout,
    WorkoutBlock,
)
from deadbug_api.models.base import Base
from deadbug_api.units import from_kg_or_none, to_kg_or_none

BLOCK_FIELDS = (
    "name",
    "flow",
    "rounds",
    "lead_in_s_override",
    "switch_sides_s_override",
    "rest_after_exercise_s_override",
    "rest_between_rounds_s_override",
)
BLOCK_EXERCISE_FIELDS = (
    "exercise_id",
    "tracks_reps",
    "tracks_duration",
    "tracks_weight",
    "tracks_distance",
    "tracks_band",
    "target_reps",
    "target_reps_max",
    "target_duration_s",
    "target_weight_kg",
    "target_weight_unit",
    "target_band_id",
    "resistance",
    "sides",
    "lead_in_s_override",
    "switch_sides_s_override",
    "rest_after_exercise_s_override",
    "notes",
)


class StaleVersion(HTTPException):
    """The app offers to reload on this one's code; other 409s keep your changes."""

    CODE = "stale_version"

    def __init__(self, what: str) -> None:
        super().__init__(
            status.HTTP_409_CONFLICT,
            {
                "message": f"This {what} changed since you opened it. "
                "Reload to get the latest version.",
                "code": self.CODE,
            },
        )


# Folders


def check_folder(db: Session, user: User, folder_id: uuid.UUID | None) -> uuid.UUID | None:
    """The folder to file something in: one of yours, or None. 422 otherwise."""
    if folder_id is None:
        return None
    folder = db.scalar(
        select(Folder).where(
            Folder.id == folder_id, Folder.user_id == user.id, Folder.deleted_at.is_(None)
        )
    )
    if folder is None:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Unknown folder")
    return folder.id


def drop_empty_folders(db: Session, user: User, left: Iterable[uuid.UUID | None]) -> None:
    """Delete any of the folders something just [left] (moved out of, or was deleted from)
    that no current workout or block is in any more. A folder only shows as a heading over
    what's in it, so an empty one would be invisible. A folder that was never used is
    left alone: it was just made, for something about to go in it."""
    ids = {f for f in left if f is not None}
    if not ids:
        return
    db.flush()
    in_use = (
        select(Workout.folder_id)
        .where(
            Workout.user_id == user.id,
            Workout.is_current,
            Workout.deleted_at.is_(None),
            Workout.folder_id.in_(ids),
        )
        .union(
            select(Block.folder_id).where(
                Block.user_id == user.id,
                Block.is_current,
                Block.deleted_at.is_(None),
                Block.folder_id.in_(ids),
            )
        )
    )
    db.execute(
        update(Folder)
        .where(
            Folder.user_id == user.id,
            Folder.deleted_at.is_(None),
            Folder.id.in_(ids),
            Folder.id.not_in(in_use),
        )
        .values(deleted_at=func.now(), updated_at=func.now())
        .execution_options(synchronize_session=False)
    )


# Loading


def get_workout(db: Session, user: User, workout_id: uuid.UUID) -> Workout:
    """Any live version of one of the user's workouts, current or not."""
    workout = db.scalar(
        select(Workout).where(
            Workout.id == workout_id, Workout.user_id == user.id, Workout.deleted_at.is_(None)
        )
    )
    if workout is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Workout not found")
    return workout


def get_block(db: Session, user: User, block_id: uuid.UUID) -> Block:
    block = db.scalar(
        select(Block).where(
            Block.id == block_id, Block.user_id == user.id, Block.deleted_at.is_(None)
        )
    )
    if block is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Block not found")
    return block


def workout_out(db: Session, workout: Workout) -> schemas.WorkoutOut:
    placements = db.scalars(
        select(WorkoutBlock)
        .where(WorkoutBlock.workout_id == workout.id, WorkoutBlock.deleted_at.is_(None))
        .order_by(WorkoutBlock.position)
    ).all()
    pinned = db.scalars(select(Block).where(Block.id.in_({p.block_id for p in placements})))
    blocks = {b.id: b for b in blocks_out(db, list(pinned))}
    return schemas.WorkoutOut.model_validate(
        {
            **_columns(workout, Workout),
            "folder": workout.folder,
            "blocks": [
                {**_columns(p, WorkoutBlock), "block": blocks[p.block_id]} for p in placements
            ],
        }
    )


def block_out(db: Session, block: Block) -> schemas.BlockOut:
    return blocks_out(db, [block])[0]


def blocks_out(db: Session, blocks: Sequence[Block]) -> list[schemas.BlockOut]:
    """These blocks as the API shows them, in the same order. A fixed number of queries
    however many there are: their exercises, any those were merged into, the bands they
    target, the workouts using them and their folders, each loaded for all at once."""
    ids = [b.id for b in blocks]
    rows = db.execute(
        select(BlockExercise, Exercise)
        .join(Exercise, Exercise.id == BlockExercise.exercise_id)
        .where(BlockExercise.block_id.in_(ids), BlockExercise.deleted_at.is_(None))
        .order_by(BlockExercise.block_id, BlockExercise.position)
    ).all()
    merged_ids = {named.merged_into_id for _, named in rows if named.merged_into_id is not None}
    merged = {e.id: e for e in db.scalars(select(Exercise).where(Exercise.id.in_(merged_ids)))}
    shown = {
        be.id: merged[named.merged_into_id] if named.merged_into_id is not None else named
        for be, named in rows
    }
    # A built-in exercise has no bands of its own: an entry's comes from its target band.
    band_ids = {
        be.target_band_id
        for be, _ in rows
        if shown[be.id].band_kind_id is None and be.target_band_id is not None
    }
    band_kinds = {
        band: kind
        for band, kind in db.execute(select(Band.id, Band.kind_id).where(Band.id.in_(band_ids)))
    }
    exercises: dict[uuid.UUID, list[dict[str, Any]]] = {i: [] for i in ids}
    for be, named in rows:
        exercise = shown[be.id]
        entry = entry_fields(be, named, exercise)
        band_kind = exercise.band_kind_id
        if band_kind is None and entry["target_band_id"] is not None:
            band_kind = band_kinds[entry["target_band_id"]]
        exercises[be.block_id].append(
            {
                **_columns(be, BlockExercise),
                **entry,
                "exercise_name": exercise.name,
                "resistances": exercise.resistances,
                "band_kind_id": band_kind,
                "target_weight": from_kg_or_none(be.target_weight_kg, be.target_weight_unit),
            }
        )
    used_in: dict[uuid.UUID, list[dict[str, Any]]] = {i: [] for i in ids}
    for block_id, workout_id, name in db.execute(
        select(WorkoutBlock.block_id, Workout.id, Workout.name)
        .join(Workout, Workout.id == WorkoutBlock.workout_id)
        .where(
            WorkoutBlock.block_id.in_(ids),
            WorkoutBlock.deleted_at.is_(None),
            Workout.is_current,
            Workout.deleted_at.is_(None),
        )
        .order_by(func.lower(Workout.name), Workout.id)
    ):
        # A workout can use one block twice: list it once.
        if not any(w["id"] == workout_id for w in used_in[block_id]):
            used_in[block_id].append({"id": workout_id, "name": name})
    folder_ids = {b.folder_id for b in blocks if b.folder_id is not None}
    folders = {f.id: f for f in db.scalars(select(Folder).where(Folder.id.in_(folder_ids)))}
    return [
        schemas.BlockOut.model_validate(
            {
                **_columns(block, Block),
                "folder": folders.get(block.folder_id) if block.folder_id else None,
                "used_in": used_in[block.id],
                "exercises": exercises[block.id],
            }
        )
        for block in blocks
    ]


def _check_not_negative(fields: dict[str, Any], exercise: Exercise) -> None:
    if (fields["target_weight_kg"] or 0) < 0:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            f"The target weight for {exercise.name} is below zero",
        )


def entry_fields(be: BlockExercise, named: Exercise, shown: Exercise) -> dict[str, Any]:
    """An entry's fields as they are now: [named] is the exercise it was saved with, [shown]
    the one that was merged into, if it was. With resistances to choose from, the one it
    starts with decides whether it has a weight or a band."""
    fields = {f: getattr(be, f) for f in BLOCK_EXERCISE_FIELDS}
    fields["exercise_id"] = shown.id
    if not shown.resistances:
        return fields | {"resistance": None}
    used = resistance.in_use(named, be.resistance, weight=be.tracks_weight, band=be.tracks_band)
    if used not in shown.resistances:  # no longer offered
        used = shown.default_resistance
    return fields | {
        "resistance": used,
        "tracks_weight": used in resistance.WEIGHTED,
        "tracks_band": used == "band",
    }


def entry_band_kind(db: Session, entry: dict[str, Any], exercise: Exercise) -> uuid.UUID | None:
    """The set of bands to choose from. A built-in exercise has none of its own, so there
    it's the target band's."""
    if exercise.band_kind_id is None and entry["target_band_id"] is not None:
        return db.get_one(Band, entry["target_band_id"]).kind_id
    return exercise.band_kind_id


def _columns(row: Any, model: type[Base]) -> dict[str, Any]:
    return {c.key: getattr(row, c.key) for c in model.__table__.columns}


def blocks_using(db: Session, exercise_id: uuid.UUID) -> Sequence[Block]:
    """Current, live blocks (archived included) with this exercise in them."""
    return db.scalars(
        select(Block)
        .where(
            Block.is_current,
            Block.deleted_at.is_(None),
            Block.id.in_(
                select(BlockExercise.block_id).where(
                    BlockExercise.exercise_id == exercise_id, BlockExercise.deleted_at.is_(None)
                )
            ),
        )
        .order_by(func.lower(Block.name), Block.id)
    ).all()


def workouts_using(db: Session, block_ids: list[uuid.UUID]) -> Sequence[Workout]:
    """Current, live workouts (archived included) that pin any of these block versions."""
    return db.scalars(
        select(Workout)
        .where(
            Workout.is_current,
            Workout.deleted_at.is_(None),
            Workout.id.in_(
                select(WorkoutBlock.workout_id).where(
                    WorkoutBlock.block_id.in_(block_ids), WorkoutBlock.deleted_at.is_(None)
                )
            ),
        )
        .order_by(func.lower(Workout.name), Workout.id)
    ).all()


# Saving


def save_workout(
    db: Session, user: User, body: schemas.WorkoutIn, replaces: Workout | None = None
) -> Workout:
    """Create a workout, or save a new version of `replaces`. Commits.

    Rolls back everything and raises on any rejection, e.g. a stale version.
    """
    try:
        return _save_workout(db, user, body, replaces)
    except Exception:
        db.rollback()
        raise


def _save_workout(
    db: Session, user: User, body: schemas.WorkoutIn, replaces: Workout | None
) -> Workout:
    saver = _Saver(db, user)
    block_ids = [saver.resolve_block(p.block) for p in body.blocks]

    new = Workout(
        id=body.id if replaces is None and body.id else uuid.uuid4(),
        user_id=user.id,
        name=body.name,
        notes=body.notes,
        folder_id=check_folder(db, user, body.folder_id)
        if "folder_id" in body.model_fields_set
        else replaces.folder_id
        if replaces
        else None,
        archived_at=replaces.archived_at if replaces else None,
    )
    db.add(new)
    for position, (placement, block_id) in enumerate(zip(body.blocks, block_ids, strict=True)):
        db.add(
            WorkoutBlock(
                workout_id=new.id,
                block_id=block_id,
                position=position,
                rounds_override=placement.rounds_override,
                rest_after_block_s_override=placement.rest_after_block_s_override,
            )
        )
    db.flush()
    if replaces is not None:
        _supersede(db, Workout, replaces.id, new.id, "workout")
    saver.finish(skip_workout_ids={new.id})
    drop_empty_folders(db, user, [replaces.folder_id if replaces else None, *saver.left])
    db.commit()
    return new


def save_block(db: Session, user: User, body: schemas.BlockIn) -> Block:
    """Create a block, or save a new version of the block body.id. Commits.

    Rolls back everything and raises on any rejection.
    """
    try:
        saver = _Saver(db, user)
        block_id = saver.resolve_block(body)
        saver.finish()
        drop_empty_folders(db, user, saver.left)
        db.commit()
    except Exception:
        db.rollback()
        raise
    return db.get_one(Block, block_id)


class _Saver:
    """Works out which blocks a save creates, then cascades block edits to workouts."""

    def __init__(self, db: Session, user: User) -> None:
        self.db = db
        self.user = user
        self.replaced: dict[uuid.UUID, uuid.UUID] = {}  # old block version -> new version
        self.seen: dict[uuid.UUID, tuple] = {}  # block id -> the content it was saved with
        self.left: set[uuid.UUID | None] = set()  # folders blocks were moved out of

    def resolve_block(self, body: schemas.BlockIn) -> uuid.UUID:
        """Return the block version to pin for this content, creating one if needed."""
        exercises = [self._resolve_exercise(e) for e in body.exercises]
        content = self._content(body, exercises)
        # Moving folders isn't a change to the block, so it never makes a new version.
        move = "folder_id" in body.model_fields_set
        folder_id = check_folder(self.db, self.user, body.folder_id) if move else None
        if body.id is None:
            return self._create_block(body, exercises, folder_id=folder_id).id

        block = get_block(self.db, self.user, body.id)
        if move and not body.fork:
            self.left.add(block.folder_id)
        if body.fork:
            return self._create_block(
                body, exercises, based_on=block, folder_id=folder_id if move else block.folder_id
            ).id
        if not block.is_current:
            raise StaleVersion("block")
        if body.id in self.seen:
            if self.seen[body.id] != content:
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_CONTENT,
                    f"The block {body.name} appears twice with different contents",
                )
            return self.replaced.get(body.id, body.id)
        self.seen[body.id] = content
        if self._content_of(block) == content:
            if move:
                block.folder_id = folder_id
            return block.id
        new = self._create_block(
            body,
            exercises,
            based_on=None,
            carry_from=block,
            folder_id=folder_id if move else block.folder_id,
        )
        self.replaced[block.id] = new.id
        return new.id

    def finish(self, skip_workout_ids: AbstractSet[uuid.UUID] = frozenset()) -> None:
        """Retire replaced block versions and re-pin every other workout that used them."""
        if not self.replaced:
            return
        self.db.flush()
        for old_id, new_id in self.replaced.items():
            _supersede(self.db, Block, old_id, new_id, "block")
        for workout in workouts_using(self.db, list(self.replaced)):
            if workout.id not in skip_workout_ids:
                self._repin(workout)

    def _repin(self, old: Workout) -> None:
        new = Workout(
            user_id=old.user_id,
            name=old.name,
            notes=old.notes,
            folder_id=old.folder_id,
            archived_at=old.archived_at,
        )
        self.db.add(new)
        self.db.flush()
        for placement in self.db.scalars(
            select(WorkoutBlock).where(
                WorkoutBlock.workout_id == old.id, WorkoutBlock.deleted_at.is_(None)
            )
        ):
            self.db.add(
                WorkoutBlock(
                    workout_id=new.id,
                    block_id=self.replaced.get(placement.block_id, placement.block_id),
                    position=placement.position,
                    rounds_override=placement.rounds_override,
                    rest_after_block_s_override=placement.rest_after_block_s_override,
                )
            )
        self.db.flush()
        _supersede(self.db, Workout, old.id, new.id, "workout")

    def _resolve_exercise(self, body: schemas.BlockExerciseIn) -> dict[str, Any]:
        """The entry's fields, with the exercise's defaults filled in where left out."""
        exercise = self.db.scalar(
            select(Exercise).where(
                Exercise.id == body.exercise_id,
                Exercise.deleted_at.is_(None),
                or_(Exercise.user_id.is_(None), Exercise.user_id == self.user.id),
            )
        )
        if exercise is None:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT, f"Unknown exercise {body.exercise_id}"
            )
        fields = body.model_dump(include=set(BLOCK_EXERCISE_FIELDS))
        named, exercise = exercise, resistance.shown(self.db, exercise)
        fields["exercise_id"] = exercise.id
        fields["target_weight_kg"] = to_kg_or_none(body.target_weight, body.target_weight_unit)
        for metric in ("reps", "duration", "weight", "distance"):
            if fields[f"tracks_{metric}"] is None:
                fields[f"tracks_{metric}"] = getattr(exercise, f"tracks_{metric}")
        if fields["sides"] is None:
            fields["sides"] = named.default_sides
        if exercise.resistances:
            return self._resolve_resistance(fields, named, exercise)
        fields["resistance"] = None
        _check_not_negative(fields, exercise)
        # A band only for an exercise done with one; a target band from its set.
        if fields["tracks_band"] is None:
            fields["tracks_band"] = exercise.band_kind_id is not None
        fields["tracks_band"] = fields["tracks_band"] and exercise.band_kind_id is not None
        if not fields["tracks_band"]:
            fields["target_band_id"] = None
        elif fields["target_band_id"] is not None:
            band = self.db.get(Band, fields["target_band_id"])
            if band is None or band.kind_id != exercise.band_kind_id:
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_CONTENT,
                    f"The target band for {exercise.name} isn't from its set of bands",
                )
        return fields

    def _resolve_resistance(
        self, fields: dict[str, Any], named: Exercise, exercise: Exercise
    ) -> dict[str, Any]:
        """What it starts with decides whether the entry has a weight or a band."""
        used = resistance.in_use(
            named,
            fields["resistance"],
            weight=fields["target_weight_kg"] is not None or named.tracks_weight,
            band=fields["target_band_id"] is not None,
        )
        if used not in exercise.resistances:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                f"{exercise.name} isn't done with that",
            )
        fields["resistance"] = used
        fields["tracks_weight"] = used in resistance.WEIGHTED
        fields["tracks_band"] = used == "band"
        if used != resistance.LOADED:
            _check_not_negative(fields, exercise)
        if not fields["tracks_weight"]:
            fields["target_weight_kg"] = fields["target_weight_unit"] = None
        if not fields["tracks_band"]:
            fields["target_band_id"] = None
        elif fields["target_band_id"] is not None:
            bands.check_owned(self.db, self.user, band_ids=[fields["target_band_id"]])
            kind_id = self.db.get_one(Band, fields["target_band_id"]).kind_id
            if exercise.band_kind_id not in (None, kind_id):
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_CONTENT,
                    f"The target band for {exercise.name} isn't from its set of bands",
                )
        return fields

    def _create_block(
        self,
        body: schemas.BlockIn,
        exercises: list[dict[str, Any]],
        based_on: Block | None = None,
        carry_from: Block | None = None,
        folder_id: uuid.UUID | None = None,
    ) -> Block:
        block = Block(
            user_id=self.user.id,
            folder_id=folder_id,
            based_on_block_id=based_on.id if based_on else None,
            archived_at=carry_from.archived_at if carry_from else None,
            **{f: getattr(body, f) for f in BLOCK_FIELDS},
        )
        if carry_from is not None:  # a new version keeps its fork history
            block.based_on_block_id = carry_from.based_on_block_id
        self.db.add(block)
        self.db.flush()
        for position, fields in enumerate(exercises):
            self.db.add(BlockExercise(block_id=block.id, position=position, **fields))
        return block

    @staticmethod
    def _content(body: schemas.BlockIn, exercises: list[dict[str, Any]]) -> tuple:
        return (
            tuple(getattr(body, f) for f in BLOCK_FIELDS),
            tuple(tuple(e[f] for f in BLOCK_EXERCISE_FIELDS) for e in exercises),
        )

    def _content_of(self, block: Block) -> tuple:
        entries = self.db.execute(
            select(BlockExercise, Exercise)
            .join(Exercise, Exercise.id == BlockExercise.exercise_id)
            .where(BlockExercise.block_id == block.id, BlockExercise.deleted_at.is_(None))
            .order_by(BlockExercise.position)
        )
        return (
            tuple(getattr(block, f) for f in BLOCK_FIELDS),
            tuple(
                tuple(
                    entry_fields(be, named, resistance.shown(self.db, named))[f]
                    for f in BLOCK_EXERCISE_FIELDS
                )
                for be, named in entries
            ),
        )


def _supersede(
    db: Session, model: type[Workout] | type[Block], old_id: uuid.UUID, new_id: uuid.UUID, what: str
) -> None:
    """Point the old version at the new one, only if it's still current."""
    # An UPDATE's result is a CursorResult, which has the row count.
    result = cast(
        CursorResult[Any],
        db.execute(
            update(model)
            .where(model.id == old_id, model.superseded_by.is_(None))
            .values(superseded_by=new_id, updated_at=func.now())
            .execution_options(synchronize_session=False)
        ),
    )
    if result.rowcount != 1:
        raise StaleVersion(what)
    db.expire_all()
