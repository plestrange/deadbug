"""Your account and the defaults that plan and timer settings fall back to."""

from fastapi import APIRouter

from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db

router = APIRouter(prefix="/me", tags=["account"])


@router.get("")
def get_me(user: CurrentUser) -> schemas.Me:
    return schemas.Me.model_validate(user)


@router.patch("")
def update_me(db: Db, user: CurrentUser, body: schemas.MeUpdate) -> schemas.Me:
    for key, value in body.model_dump(exclude_unset=True, exclude_none=True).items():
        setattr(user, key, value)
    db.commit()
    return schemas.Me.model_validate(user)
