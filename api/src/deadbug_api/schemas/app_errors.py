"""The phone's error log, uploaded to read on the server."""

from datetime import datetime
from typing import Literal

from pydantic import (
    Field,
    ValidationInfo,
    field_validator,
)

from deadbug_api.schemas.common import ApiModel

AppErrorKind = Literal["flutter", "async", "opened"]


class AppErrorIn(ApiModel):
    """A line of the phone's error log. Sending the same id again updates it."""

    id: str = Field(min_length=1, max_length=100)
    time: datetime
    kind: AppErrorKind
    message: str = Field(max_length=20_000)
    route: str | None = Field(None, max_length=2_000)
    stack: str | None = Field(None, max_length=20_000)
    count: int = Field(1, ge=1)
    app_build: str | None = Field(None, max_length=50)

    @field_validator("message", "route", "stack", mode="before")
    @classmethod
    def _storable(cls, v: object, info: ValidationInfo) -> object:
        """Cut and cleaned rather than refused: one refused line fails the whole batch,
        and the phone sends it again every time. Postgres takes neither NUL nor half
        an emoji (a lone surrogate)."""
        if not isinstance(v, str):
            return v
        v = v.replace("\x00", "").encode("utf-8", "replace").decode("utf-8")
        return v[: 2_000 if info.field_name == "route" else 20_000]


class AppError(ApiModel):
    id: str
    time: datetime
    kind: AppErrorKind
    message: str
    route: str | None
    stack: str | None
    count: int
    app_build: str | None
    received_at: datetime
