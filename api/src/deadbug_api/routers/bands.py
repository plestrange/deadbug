"""Your sets of resistance bands."""

from fastapi import APIRouter

from deadbug_api import bands, schemas
from deadbug_api.deps import CurrentUser, Db

router = APIRouter(prefix="/bands", tags=["bands"])


@router.get("")
def get_bands(db: Db, user: CurrentUser) -> schemas.Bands:
    """Every set of bands, removed ones included so old workouts can show them. A new
    account starts with mini loops, power bands and therapy bands."""
    return bands.get_bands(db, user)


@router.put("")
def save_bands(db: Db, user: CurrentUser, body: schemas.BandsIn) -> schemas.Bands:
    """Replace your sets of bands with these, in this order, each lightest first. A set
    an exercise uses can't be removed."""
    return bands.save_bands(db, user, body)
