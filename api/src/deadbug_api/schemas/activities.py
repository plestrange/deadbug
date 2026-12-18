"""Activities: runs and rides recorded on a watch, imported from Health Connect."""

import uuid
from datetime import datetime
from typing import Literal, Self

from pydantic import (
    Field,
    field_validator,
    model_validator,
)

from deadbug_api.schemas.common import HEART_RATE_MAX, TEXT_MAX, ApiModel, NonNegative

Sport = Literal["running", "cycling", "walking", "other"]
Feeling = Literal["great", "ok", "tough", "pain"]


class ActivityIn(ApiModel):
    """One activity as read from Health Connect. Sending it again updates it."""

    sport: Sport
    # No length limits on these three: the phone passes on whatever another app wrote,
    # and one refused record would stop every later import. The batch limit and Cloud
    # Run's 32 MB request cap still bound them.
    source_record_id: str = Field(min_length=1, description="Health Connect's record ID")
    source_app: str = Field(description="The app that recorded it, e.g. Garmin Connect")
    external_id: str | None = Field(
        None, description="That app's own ID; Garmin Connect's activity number"
    )
    started_at: datetime
    ended_at: datetime
    utc_offset_s: int | None = None
    duration_s: NonNegative = Field(description="Moving time")
    distance_m: float | None = Field(None, ge=0)
    distance_estimated: bool = Field(False, description="Worked out from speed readings")
    elevation_gain_m: float | None = Field(None, ge=0)
    calories_kcal: NonNegative | None = None
    heart_rate_avg: NonNegative | None = None
    heart_rate_max: NonNegative | None = None
    # No length limit here either: a long ride can have more readings than the chart needs,
    # and refusing it would stop every later import. Thinned to HEART_RATE_MAX instead.
    heart_rate: list[tuple[NonNegative, NonNegative]] | None = Field(
        None,
        description=f"[seconds from the start, bpm] readings, thinned to {HEART_RATE_MAX}",
    )

    @field_validator("heart_rate")
    @classmethod
    def _thin_heart_rate(cls, v: list[tuple[int, int]] | None) -> list[tuple[int, int]] | None:
        if v is None or len(v) <= HEART_RATE_MAX:
            return v
        return [v[i * len(v) // HEART_RATE_MAX] for i in range(HEART_RATE_MAX)]

    @model_validator(mode="after")
    def _ends_after_start(self) -> Self:
        if self.ended_at < self.started_at:
            raise ValueError("ended_at is before started_at")
        return self


class ActivityManualIn(ApiModel):
    """A run or ride you add by hand: done without the watch, or one Garmin never sent."""

    sport: Literal["running", "cycling"]
    started_at: datetime
    utc_offset_s: int | None = None
    duration_s: int = Field(gt=0, le=7 * 24 * 3600, description="Moving time")
    distance_m: float | None = Field(None, ge=0)
    heart_rate_avg: int | None = Field(None, ge=20, le=250)
    feeling: Feeling | None = None
    notes: str | None = Field(None, max_length=TEXT_MAX)


class ActivitySummary(ApiModel):
    id: uuid.UUID
    sport: Sport
    started_at: datetime
    ended_at: datetime
    utc_offset_s: int | None
    duration_s: int
    distance_m: float | None
    distance_estimated: bool
    distance_entered: bool
    heart_rate_avg: int | None
    feeling: Feeling | None


class Activity(ActivitySummary):
    source_app: str
    external_id: str | None
    elevation_gain_m: float | None
    calories_kcal: int | None
    heart_rate_max: int | None
    heart_rate: list[tuple[int, int]] | None
    notes: str | None
    hidden: bool


class ActivityUpdate(ApiModel):
    """Only the fields you send are changed; send null to clear feeling, notes,
    distance or heart rate. What was measured can only be changed on activities
    added by hand."""

    feeling: Feeling | None = None
    notes: str | None = Field(None, max_length=TEXT_MAX)
    hidden: bool | None = None
    sport: Literal["running", "cycling"] | None = None
    started_at: datetime | None = None
    utc_offset_s: int | None = None
    duration_s: int | None = Field(None, gt=0, le=7 * 24 * 3600)
    distance_m: float | None = Field(None, ge=0)
    heart_rate_avg: int | None = Field(None, ge=20, le=250)
