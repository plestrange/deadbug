"""Running loops: routes you run again and again."""

import uuid
from typing import Annotated

from pydantic import ConfigDict, Field, StringConstraints, field_validator

from deadbug_api.schemas.common import NAME_MAX, ApiModel

POINTS_MAX = 5_000  # the app thins a route to fewer

LoopName = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=NAME_MAX)
]
LoopDistance = Annotated[float, Field(gt=0, le=1_000_000, allow_inf_nan=False)]
Latitude = Annotated[float, Field(ge=-90, le=90, allow_inf_nan=False)]
Longitude = Annotated[float, Field(ge=-180, le=180, allow_inf_nan=False)]


class LoopIn(ApiModel):
    id: uuid.UUID = Field(description="Generated on the device")
    name: LoopName
    distance_m: LoopDistance
    points: list[tuple[Latitude, Longitude]] = Field(
        min_length=2, max_length=POINTS_MAX, description="The route, as [latitude, longitude]"
    )


class LoopUpdate(ApiModel):
    """What to change; anything left out stays. A loop's points can't change."""

    model_config = ConfigDict(extra="forbid")

    name: LoopName | None = None
    distance_m: LoopDistance | None = None

    @field_validator("name", "distance_m")
    @classmethod
    def _not_null(cls, value: str | float | None) -> str | float:
        if value is None:
            raise ValueError("Leave it out to keep it as it is")
        return value


class LoopOut(ApiModel):
    id: uuid.UUID
    name: str
    distance_m: float
    points: list[tuple[float, float]]
