"""The exercise library: built-in exercises plus your own, and your notes on them."""

import uuid

from fastapi import APIRouter, HTTPException, Response, status
from sqlalchemy import ColumnElement, func, or_, select
from sqlalchemy.orm import aliased

from deadbug_api import bands, plans, resistance, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Exercise, ExerciseNote, User
from deadbug_api.models.enums import ExerciseSource
from deadbug_api.models.exercises import RESISTANCES
from deadbug_api.names import exercise_name_key, tidy_exercise_name

router = APIRouter(prefix="/exercises", tags=["exercises"])


def _visible_to(user: User):
    """Live built-in exercises plus the user's own, merged ones included."""
    return select(Exercise).where(
        Exercise.deleted_at.is_(None),
        or_(Exercise.user_id.is_(None), Exercise.user_id == user.id),
    )


def _get_visible(db: Db, user: User, exercise_id: uuid.UUID) -> Exercise:
    exercise = db.scalar(_visible_to(user).where(Exercise.id == exercise_id))
    if exercise is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Exercise not found")
    return resistance.shown(db, exercise)


def _get_own(db: Db, user: User, exercise_id: uuid.UUID) -> Exercise:
    exercise = _get_visible(db, user, exercise_id)
    if exercise.user_id != user.id:
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            "Built-in exercises can't be changed. Duplicate it to make your own version.",
        )
    return exercise


def _check_name_free(db: Db, user: User, name: str, ignore_id: uuid.UUID | None = None) -> None:
    """Custom names are unique per user, ignoring case, punctuation and plurals. The
    name is checked as it will be saved, tidied."""
    key = exercise_name_key(tidy_exercise_name(name))
    if not key:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "The name needs at least one letter or digit"
        )
    query = select(Exercise).where(
        Exercise.user_id == user.id,
        Exercise.name_key == key,
        Exercise.deleted_at.is_(None),
    )
    if ignore_id is not None:
        query = query.where(Exercise.id != ignore_id)
    clash = db.scalar(query)
    if clash is not None:
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            {"message": f"You already have {clash.name}", "existing_id": str(clash.id)},
        )


def _name_taken(db: Db, user: User, name: str) -> bool:
    return (
        db.scalar(
            select(Exercise.id).where(
                Exercise.user_id == user.id,
                Exercise.name_key == exercise_name_key(tidy_exercise_name(name)),
                Exercise.deleted_at.is_(None),
            )
        )
        is not None
    )


def _copy_name(db: Db, user: User, name: str) -> str:
    """The original's name if it's free, else "Name (copy)", "Name (copy 2)" and so on."""
    candidates = [name, f"{name} (copy)"]
    candidates += (f"{name} (copy {n})" for n in range(2, 100))
    for candidate in candidates:
        if not _name_taken(db, user, candidate):
            return candidate
    raise HTTPException(status.HTTP_409_CONFLICT, f"Too many copies of {name}")


def _with_resistances(fields: dict) -> dict:
    """With a choice of resistances, the one it starts with decides whether it has a weight."""
    offered = [r for r in RESISTANCES if r in fields["resistances"]]
    if resistance.LOADED in offered:  # it covers these
        offered = [r for r in offered if r not in ("bodyweight", "weight")]
    usual = fields.get("default_resistance")
    if not offered:
        return fields | {"resistances": [], "default_resistance": None}
    if usual not in offered:
        usual = next(r for r in fields["resistances"] if r in offered)
    return fields | {
        "resistances": offered,
        "default_resistance": usual,
        "tracks_weight": usual in resistance.WEIGHTED,
    }


def _check_band(
    db: Db, user: User, band_kind_id: uuid.UUID | None, tracks_weight: bool, choice: bool
) -> None:
    """A band from one of your sets, and not a weight as well unless there's a [choice]."""
    if band_kind_id is None:
        return
    if tracks_weight and not choice:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "An exercise uses a band or a weight, not both"
        )
    bands.check_owned(db, user, kind_ids=[band_kind_id])


def _note(db: Db, user: User, exercise_id: uuid.UUID) -> ExerciseNote | None:
    """Your note on it, else one on an exercise merged into it."""
    return db.scalar(
        select(ExerciseNote)
        .join(Exercise, Exercise.id == ExerciseNote.exercise_id)
        .where(
            ExerciseNote.user_id == user.id,
            resistance.shown_id == exercise_id,
            ExerciseNote.deleted_at.is_(None),
        )
        .order_by(Exercise.merged_into_id.is_not(None), ExerciseNote.updated_at.desc())
        .limit(1)
    )


def _merged(db: Db, *ids: uuid.UUID) -> dict[uuid.UUID, list[Exercise]]:
    """The exercises merged into each of these (or into any, with none given)."""
    query = select(Exercise).where(Exercise.merged_into_id.is_not(None))
    if ids:
        query = query.where(Exercise.merged_into_id.in_(ids))
    merged: dict[uuid.UUID, list[Exercise]] = {}
    for e in db.scalars(query.order_by(Exercise.name)):
        if e.merged_into_id is not None:  # always, given the query; says so to mypy
            merged.setdefault(e.merged_into_id, []).append(e)
    return merged


def _summary(
    exercise: Exercise, merged: dict[uuid.UUID, list[Exercise]], lasts: dict[uuid.UUID, dict]
) -> schemas.ExerciseSummary:
    return schemas.ExerciseSummary.model_validate(
        {
            **_columns(exercise),
            "custom": exercise.user_id is not None,
            "also_known_as": [e.name for e in merged.get(exercise.id, [])],
            "lasts": lasts.get(exercise.id, {}),
        }
    )


def _detail(db: Db, user: User, exercise: Exercise) -> schemas.Exercise:
    note = _note(db, user, exercise.id)
    merged = _merged(db, exercise.id).get(exercise.id, [])
    return schemas.Exercise.model_validate(
        {
            **_columns(exercise),
            "custom": exercise.user_id is not None,
            "also_known_as": [e.name for e in merged],
            "lasts": resistance.last_sets(db, user).get(exercise.id, {}),
            "versions": [
                {"name": e.name, "resistance": e.default_resistance, "instructions": e.instructions}
                for e in merged
            ],
            "note": note.note if note else None,
        }
    )


def _columns(exercise: Exercise) -> dict:
    return {c.key: getattr(exercise, c.key) for c in Exercise.__table__.columns}


@router.get("")
def list_exercises(
    db: Db, user: CurrentUser, search: str | None = None, custom_only: bool = False
) -> list[schemas.ExerciseSummary]:
    """Built-in and custom exercises, sorted by name.

    `search` matches part of the name, also ignoring case, punctuation and plurals, so
    "bird-dogs" finds "Bird dog". The name of a merged exercise finds the one it's in.
    """
    query = (
        _visible_to(user)
        .where(Exercise.merged_into_id.is_(None))
        .order_by(func.lower(Exercise.name), Exercise.id)
    )
    if custom_only:
        query = query.where(Exercise.user_id == user.id)
    if search:
        key = exercise_name_key(search)

        def named(e) -> ColumnElement[bool]:
            matches = e.name.icontains(search.strip(), autoescape=True)
            return matches | e.name_key.contains(key, autoescape=True) if key else matches

        old = aliased(Exercise)
        query = query.where(
            named(Exercise)
            | Exercise.id.in_(
                select(old.merged_into_id).where(old.merged_into_id.is_not(None), named(old))
            )
        )
    merged, lasts = _merged(db), resistance.last_sets(db, user)
    return [_summary(e, merged, lasts) for e in db.scalars(query)]


@router.get("/{exercise_id}")
def get_exercise(db: Db, user: CurrentUser, exercise_id: uuid.UUID) -> schemas.Exercise:
    return _detail(db, user, _get_visible(db, user, exercise_id))


@router.post("", status_code=status.HTTP_201_CREATED)
def create_exercise(db: Db, user: CurrentUser, body: schemas.ExerciseCreate) -> schemas.Exercise:
    _check_name_free(db, user, body.name)
    fields = _with_resistances(body.model_dump(exclude_none=True))
    _check_band(
        db, user, body.band_kind_id, fields["tracks_weight"], choice=bool(fields["resistances"])
    )
    exercise = Exercise(user_id=user.id, source=ExerciseSource.custom, **fields)
    db.add(exercise)
    db.commit()
    return _detail(db, user, exercise)


@router.patch("/{exercise_id}")
def update_exercise(
    db: Db, user: CurrentUser, exercise_id: uuid.UUID, body: schemas.ExerciseUpdate
) -> schemas.Exercise:
    exercise = _get_own(db, user, exercise_id)
    changes = body.model_dump(exclude_unset=True)
    if "name" in changes:
        _check_name_free(db, user, changes["name"], ignore_id=exercise.id)
    if changes.get("resistances", exercise.resistances):  # the choice decides tracks_weight
        changes |= _with_resistances(
            {
                "resistances": exercise.resistances,
                "default_resistance": exercise.default_resistance,
            }
            | changes
        )
    elif exercise.resistances:
        changes |= {"resistances": [], "default_resistance": None}
    else:
        changes.pop("resistances", None)
        changes.pop("default_resistance", None)
    _check_band(
        db,
        user,
        changes.get("band_kind_id", exercise.band_kind_id),
        changes.get("tracks_weight", exercise.tracks_weight),
        choice=bool(changes.get("resistances", exercise.resistances)),
    )
    for key, value in changes.items():
        setattr(exercise, key, value)
    db.commit()
    return _detail(db, user, exercise)


@router.delete("/{exercise_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_exercise(db: Db, user: CurrentUser, exercise_id: uuid.UUID) -> Response:
    """Soft delete: history that uses it keeps working.

    An exercise in a block, archived ones included, is refused with 409 naming them:
    every later save of the block would be refused otherwise. Take it out of those
    blocks first.
    """
    exercise = _get_own(db, user, exercise_id)
    using = plans.blocks_using(db, exercise.id)
    if using:
        names = ", ".join(
            f"{b.name} (archived)" if b.archived_at is not None else b.name for b in using
        )
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            f"{exercise.name} is in {names}. Take it out of "
            f"{'that block' if len(using) == 1 else 'those blocks'} first.",
        )
    exercise.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/{exercise_id}/duplicate", status_code=status.HTTP_201_CREATED)
def duplicate_exercise(
    db: Db, user: CurrentUser, exercise_id: uuid.UUID, body: schemas.ExerciseDuplicate
) -> schemas.Exercise:
    """Copy any exercise, built-in or your own, into a custom one you can edit. With no
    name given, the copy takes the original's name, or "Name (copy)" if you already have
    an exercise called that."""
    original = _get_visible(db, user, exercise_id)
    if body.name:
        name = body.name
        _check_name_free(db, user, name)
    else:
        name = _copy_name(db, user, original.name)
    copied = {
        key: getattr(original, key)
        for key in schemas.ExerciseCreate.model_fields
        if key not in {"id", "name"}
    }
    exercise = Exercise(
        id=body.id or uuid.uuid4(),
        user_id=user.id,
        source=ExerciseSource.custom,
        based_on_exercise_id=original.id,
        name=name,
        link_group=original.link_group,
        **copied,
    )
    db.add(exercise)
    db.commit()
    return _detail(db, user, exercise)


@router.put("/{exercise_id}/note")
def set_note(
    db: Db, user: CurrentUser, exercise_id: uuid.UUID, body: schemas.NoteBody
) -> schemas.Exercise:
    """Your note on any exercise, built-in or custom. One per exercise."""
    exercise = _get_visible(db, user, exercise_id)
    note = _note(db, user, exercise.id)
    if note is None:
        db.add(ExerciseNote(user_id=user.id, exercise_id=exercise.id, note=body.note))
    else:
        note.note = body.note
    db.commit()
    return _detail(db, user, exercise)


@router.delete("/{exercise_id}/note", status_code=status.HTTP_204_NO_CONTENT)
def delete_note(db: Db, user: CurrentUser, exercise_id: uuid.UUID) -> Response:
    exercise = _get_visible(db, user, exercise_id)
    note = _note(db, user, exercise.id)
    if note is not None:
        note.deleted_at = func.now()
        db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
