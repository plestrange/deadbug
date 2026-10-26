"""The exercise library: built-in exercises plus your own, and your notes on them."""

import uuid

from fastapi import APIRouter, HTTPException, Response, status
from sqlalchemy import func, or_, select

from deadbug_api import media as media_lib
from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db, MediaLinks, Store, WgerSource
from deadbug_api.models import Exercise, ExerciseMedia, ExerciseNote, User
from deadbug_api.models.enums import ExerciseSource, MediaSource
from deadbug_api.names import exercise_name_key, tidy_exercise_name

router = APIRouter(prefix="/exercises", tags=["exercises"])


def _visible_to(user: User):
    """Live built-in exercises plus the user's own."""
    return select(Exercise).where(
        Exercise.deleted_at.is_(None),
        or_(Exercise.user_id.is_(None), Exercise.user_id == user.id),
    )


def _get_visible(db: Db, user: User, exercise_id: uuid.UUID) -> Exercise:
    exercise = db.scalar(_visible_to(user).where(Exercise.id == exercise_id))
    if exercise is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Exercise not found")
    return exercise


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


def _note(db: Db, user: User, exercise_id: uuid.UUID) -> ExerciseNote | None:
    return db.scalar(
        select(ExerciseNote).where(
            ExerciseNote.user_id == user.id,
            ExerciseNote.exercise_id == exercise_id,
            ExerciseNote.deleted_at.is_(None),
        )
    )


def _summary(exercise: Exercise) -> schemas.ExerciseSummary:
    return schemas.ExerciseSummary.model_validate(
        {**_columns(exercise), "custom": exercise.user_id is not None}
    )


def _media(db: Db, user: User, exercise_id: uuid.UUID) -> list[ExerciseMedia]:
    """An exercise's live images: imported ones and the user's own."""
    return list(
        db.scalars(
            select(ExerciseMedia)
            .where(
                ExerciseMedia.exercise_id == exercise_id,
                ExerciseMedia.deleted_at.is_(None),
                or_(ExerciseMedia.user_id.is_(None), ExerciseMedia.user_id == user.id),
            )
            .order_by(ExerciseMedia.position, ExerciseMedia.created_at)
        )
    )


def _media_out(media: ExerciseMedia, user: User, links: MediaLinks) -> schemas.Media:
    return schemas.Media.model_validate(
        {
            **{c.key: getattr(media, c.key) for c in ExerciseMedia.__table__.columns},
            "credit": media.attribution or "",
            "url": links(media.path),
            "mine": media.user_id == user.id,
        }
    )


def _detail(db: Db, user: User, exercise: Exercise, links: MediaLinks) -> schemas.Exercise:
    note = _note(db, user, exercise.id)
    return schemas.Exercise.model_validate(
        {
            **_columns(exercise),
            "custom": exercise.user_id is not None,
            "note": note.note if note else None,
            "media": [_media_out(m, user, links) for m in _media(db, user, exercise.id)],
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
    "bird-dogs" finds "Bird dog".
    """
    query = _visible_to(user).order_by(func.lower(Exercise.name), Exercise.id)
    if custom_only:
        query = query.where(Exercise.user_id == user.id)
    if search:
        key = exercise_name_key(search)
        conditions = [Exercise.name.icontains(search.strip(), autoescape=True)]
        if key:
            conditions.append(Exercise.name_key.contains(key, autoescape=True))
        query = query.where(or_(*conditions))
    return [_summary(e) for e in db.scalars(query)]


@router.get("/{exercise_id}")
def get_exercise(
    db: Db, user: CurrentUser, links: MediaLinks, exercise_id: uuid.UUID
) -> schemas.Exercise:
    return _detail(db, user, _get_visible(db, user, exercise_id), links)


@router.post("", status_code=status.HTTP_201_CREATED)
def create_exercise(
    db: Db, user: CurrentUser, links: MediaLinks, body: schemas.ExerciseCreate
) -> schemas.Exercise:
    _check_name_free(db, user, body.name)
    fields = body.model_dump(exclude_none=True)
    exercise = Exercise(user_id=user.id, source=ExerciseSource.custom, **fields)
    db.add(exercise)
    db.commit()
    return _detail(db, user, exercise, links)


@router.patch("/{exercise_id}")
def update_exercise(
    db: Db,
    user: CurrentUser,
    links: MediaLinks,
    exercise_id: uuid.UUID,
    body: schemas.ExerciseUpdate,
) -> schemas.Exercise:
    exercise = _get_own(db, user, exercise_id)
    changes = body.model_dump(exclude_unset=True)
    if "name" in changes:
        _check_name_free(db, user, changes["name"], ignore_id=exercise.id)
    for key, value in changes.items():
        setattr(exercise, key, value)
    db.commit()
    return _detail(db, user, exercise, links)


@router.delete("/{exercise_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_exercise(db: Db, user: CurrentUser, exercise_id: uuid.UUID) -> Response:
    """Soft delete: workouts and history that use it keep working."""
    exercise = _get_own(db, user, exercise_id)
    exercise.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/{exercise_id}/duplicate", status_code=status.HTTP_201_CREATED)
def duplicate_exercise(
    db: Db,
    user: CurrentUser,
    links: MediaLinks,
    exercise_id: uuid.UUID,
    body: schemas.ExerciseDuplicate,
) -> schemas.Exercise:
    """Copy any exercise into a custom one you can edit."""
    original = _get_visible(db, user, exercise_id)
    name = body.name or original.name
    _check_name_free(db, user, name)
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
        **copied,
    )
    db.add(exercise)
    db.commit()
    return _detail(db, user, exercise, links)


@router.put("/{exercise_id}/note")
def set_note(
    db: Db, user: CurrentUser, links: MediaLinks, exercise_id: uuid.UUID, body: schemas.NoteBody
) -> schemas.Exercise:
    """Your note on any exercise, built-in or custom. One per exercise."""
    exercise = _get_visible(db, user, exercise_id)
    note = _note(db, user, exercise.id)
    if note is None:
        db.add(ExerciseNote(user_id=user.id, exercise_id=exercise.id, note=body.note))
    else:
        note.note = body.note
    db.commit()
    return _detail(db, user, exercise, links)


@router.delete("/{exercise_id}/note", status_code=status.HTTP_204_NO_CONTENT)
def delete_note(db: Db, user: CurrentUser, exercise_id: uuid.UUID) -> Response:
    exercise = _get_visible(db, user, exercise_id)
    note = _note(db, user, exercise.id)
    if note is not None:
        note.deleted_at = func.now()
        db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


# Images


@router.get("/{exercise_id}/image-search")
def search_images(
    db: Db, user: CurrentUser, source: WgerSource, exercise_id: uuid.UUID, q: str | None = None
) -> list[schemas.ImageCandidate]:
    """Images from wger you could add, for exercises whose name contains `q` (by default,
    this exercise's name). Only images you may use and can credit are offered."""
    exercise = _get_visible(db, user, exercise_id)
    try:
        found = source.search(q or exercise.name)
    except media_lib.SourceError as exc:
        raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from exc
    return [
        schemas.ImageCandidate.model_validate(
            {**vars(c), "credit": c.credit, "source": MediaSource.wger}
        )
        for c in found
    ]


@router.post("/{exercise_id}/media", status_code=status.HTTP_201_CREATED)
def add_media(
    db: Db,
    user: CurrentUser,
    store: Store,
    source: WgerSource,
    links: MediaLinks,
    exercise_id: uuid.UUID,
    body: schemas.MediaAdd,
) -> schemas.Media:
    """Copy an image from search into our storage and add it to the exercise, for you.
    Its license and author are checked with the source again first."""
    exercise = _get_visible(db, user, exercise_id)
    try:
        candidate = source.find(body.ref)
        if candidate is None:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "That image isn't available to use any more",
            )
        media = media_lib.attach(db, store, source, exercise, candidate, user.id)
    except media_lib.SourceError as exc:
        raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from exc
    db.commit()
    return _media_out(media, user, links)


@router.delete("/{exercise_id}/media/{media_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_media(
    db: Db, user: CurrentUser, store: Store, exercise_id: uuid.UUID, media_id: uuid.UUID
) -> Response:
    """Remove an image you added. Imported images stay."""
    _get_visible(db, user, exercise_id)
    media = next((m for m in _media(db, user, exercise_id) if m.id == media_id), None)
    if media is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Image not found")
    if media.user_id != user.id:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Imported images can't be removed")
    media_lib.remove(store, media)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
