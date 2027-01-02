"""The map provider's key."""

from deadbug_api.schemas.common import ApiModel


class MapKey(ApiModel):
    key: str | None
