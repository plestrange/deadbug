"""Resistance bands: your sets of bands, each lightest first.

A band's colour only ranks it within its set (a red mini loop isn't a red power band), so
an exercise names one set and each logged set names one band from it. Removing a band or
a set soft-deletes it, so workouts already logged with it still show its colour.
"""

import uuid
from collections.abc import Iterable

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DbSession

from deadbug_api import schemas
from deadbug_api.models import Band, BandKind, Exercise, User

# What a new account starts with: the bands the app was first built for. Edit them on the
# Bands screen.
DEFAULT_KINDS = (
    ("Mini loops", ("yellow", "green", "blue", "black", "red")),
    ("Power bands", ("red", "black", "purple")),
    ("Therapy bands", ()),
)


def _kinds(db: DbSession, user: User, live_only: bool = False) -> list[BandKind]:
    query = select(BandKind).where(BandKind.user_id == user.id)
    if live_only:
        query = query.where(BandKind.deleted_at.is_(None))
    return list(db.scalars(query.order_by(BandKind.position, BandKind.created_at)))


def _bands(db: DbSession, user: User, live_only: bool = False) -> list[Band]:
    query = select(Band).where(Band.user_id == user.id)
    if live_only:
        query = query.where(Band.deleted_at.is_(None))
    return list(db.scalars(query.order_by(Band.position, Band.created_at)))


def _seed_defaults(db: DbSession, user: User) -> None:
    """The first time you look, you get the default sets. Removing them all later doesn't
    bring them back."""
    for position, (name, colours) in enumerate(DEFAULT_KINDS):
        kind = BandKind(id=uuid.uuid4(), user_id=user.id, name=name, position=position)
        db.add(kind)
        db.flush()
        for i, colour in enumerate(colours):
            db.add(Band(user_id=user.id, kind_id=kind.id, colour=colour, position=i))
    db.commit()


def get_bands(db: DbSession, user: User) -> schemas.Bands:
    if not _kinds(db, user):
        _seed_defaults(db, user)
    bands_by_kind: dict[uuid.UUID, list[Band]] = {}
    for band in _bands(db, user):
        bands_by_kind.setdefault(band.kind_id, []).append(band)
    return schemas.Bands.model_validate(
        {
            "kinds": [
                {
                    "id": kind.id,
                    "name": kind.name,
                    "removed": kind.deleted_at is not None,
                    "bands": [
                        {
                            "id": b.id,
                            "colour": b.colour,
                            "note": b.note,
                            "removed": b.deleted_at is not None,
                        }
                        for b in bands_by_kind.get(kind.id, [])
                    ],
                }
                for kind in _kinds(db, user)
            ]
        }
    )


def save_bands(db: DbSession, user: User, body: schemas.BandsIn) -> schemas.Bands:
    """Make your sets match the body. Commits."""
    kind_ids = [k.id for k in body.kinds]
    band_ids = [b.id for k in body.kinds for b in k.bands]
    if len(set(kind_ids)) != len(kind_ids) or len(set(band_ids)) != len(band_ids):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "An ID is used twice")
    names = [k.name.lower() for k in body.kinds]
    if len(set(names)) != len(names):
        raise HTTPException(status.HTTP_409_CONFLICT, "Two sets of bands have the same name")

    kinds = {k.id: k for k in _kinds(db, user)}
    bands = {b.id: b for b in _bands(db, user)}
    _check_ids_free(db, BandKind, set(kind_ids) - set(kinds))
    _check_ids_free(db, Band, set(band_ids) - set(bands))

    removed_kinds = [k for k in kinds.values() if k.deleted_at is None and k.id not in kind_ids]
    in_use = db.execute(
        select(Exercise.name, BandKind.name)
        .join(BandKind, BandKind.id == Exercise.band_kind_id)
        .where(
            Exercise.band_kind_id.in_([k.id for k in removed_kinds]),
            Exercise.deleted_at.is_(None),
        )
        .order_by(Exercise.name)
    ).first()
    if in_use is not None:
        exercise_name, kind_name = in_use
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            f"{exercise_name} uses {kind_name}. Change its band first, then remove the set.",
        )

    try:
        # Removals first, so a new set can take a removed one's name.
        for removed in removed_kinds:
            removed.deleted_at = func.now()
        for old in bands.values():
            if old.deleted_at is None and old.id not in band_ids:
                old.deleted_at = func.now()
        db.flush()
        for position, kind_in in enumerate(body.kinds):
            kind = kinds.get(kind_in.id)
            if kind is None:
                kind = BandKind(id=kind_in.id, user_id=user.id)
                db.add(kind)
            kind.name = kind_in.name
            kind.position = position
            kind.deleted_at = None
            db.flush()
            for i, band_in in enumerate(kind_in.bands):
                band = bands.get(band_in.id)
                if band is None:
                    band = Band(id=band_in.id, user_id=user.id)
                    db.add(band)
                band.kind_id = kind.id
                band.colour = band_in.colour
                band.note = band_in.note
                band.position = i
                band.deleted_at = None
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Two sets of bands have the same name"
        ) from exc
    return get_bands(db, user)


def _check_ids_free(db: DbSession, model: type[Band] | type[BandKind], ids: set[uuid.UUID]) -> None:
    """New IDs mustn't belong to someone else's rows."""
    if ids and db.scalar(select(model.id).where(model.id.in_(ids))) is not None:
        raise HTTPException(status.HTTP_409_CONFLICT, "This ID is already in use")


def check_owned(
    db: DbSession,
    user: User,
    kind_ids: Iterable[uuid.UUID | None] = (),
    band_ids: Iterable[uuid.UUID | None] = (),
) -> None:
    """Every set and band named is yours (removed ones count: old workouts use them)."""
    for model, ids in ((BandKind, set(kind_ids) - {None}), (Band, set(band_ids) - {None})):
        if not ids:
            continue
        found = set(db.scalars(select(model.id).where(model.id.in_(ids), model.user_id == user.id)))
        if ids - found:
            what = "set of bands" if model is BandKind else "band"
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT, f"Unknown {what} {next(iter(ids - found))}"
            )


def ranks(db: DbSession, band_ids: Iterable[uuid.UUID]) -> dict[uuid.UUID, int]:
    """Each band's place in its set, 1 = lightest."""
    ids = set(band_ids)
    if not ids:
        return {}
    return {b.id: b.position + 1 for b in db.scalars(select(Band).where(Band.id.in_(ids)))}
