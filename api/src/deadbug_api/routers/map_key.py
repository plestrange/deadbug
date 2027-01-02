"""The map provider's key, for the phone app. The web app needs none: its domain is allowed."""

from fastapi import APIRouter, Response

from deadbug_api import schemas
from deadbug_api.config import settings
from deadbug_api.deps import CurrentUser

router = APIRouter(prefix="/map-key", tags=["maps"])


@router.get("")
def get_map_key(user: CurrentUser, response: Response) -> schemas.MapKey:
    """The key, or null when none is set. Only for accounts: it's kept out of every build."""
    response.headers["Cache-Control"] = "no-store"
    key = settings.map_key
    return schemas.MapKey(key=key.get_secret_value() if key else None)
