"""Bands: your sets of resistance bands, each lightest first."""

import uuid
from typing import Literal

from pydantic import (
    Field,
    field_validator,
)

from deadbug_api.schemas.common import LIST_MAX, NAME_MAX, ApiModel

BandColour = Literal[
    "yellow",
    "green",
    "blue",
    "black",
    "red",
    "purple",
    "tan",
    "orange",
    "pink",
    "grey",
    "silver",
    "gold",
]


class BandIn(ApiModel):
    id: uuid.UUID = Field(description="Generated on the device")
    colour: BandColour
    note: str | None = Field(None, min_length=1, max_length=NAME_MAX, description='e.g. "long"')


class BandKindIn(ApiModel):
    id: uuid.UUID = Field(description="Generated on the device")
    name: str = Field(min_length=1, max_length=NAME_MAX)
    bands: list[BandIn] = Field(max_length=LIST_MAX, description="Lightest first")

    @field_validator("name")
    @classmethod
    def _tidy(cls, name: str) -> str:
        if not name.strip():
            raise ValueError("A set of bands needs a name")
        return name.strip()


class BandsIn(ApiModel):
    """Every set as it should be now. Sets and bands left out are removed; sets already
    logged with a band still show it."""

    kinds: list[BandKindIn] = Field(max_length=LIST_MAX)


class BandOut(BandIn):
    # Responses repeat their input's fields without its length limits, so a row stored
    # before a limit existed still reads back instead of failing with a 500.
    note: str | None = None
    removed: bool


class BandKindOut(ApiModel):
    id: uuid.UUID
    name: str
    removed: bool
    bands: list[BandOut] = Field(description="Lightest first, removed ones included")


class Bands(ApiModel):
    kinds: list[BandKindOut] = Field(description="In order, removed ones included")
