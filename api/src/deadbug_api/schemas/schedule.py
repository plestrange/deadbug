"""The schedule (the Plan tab): the weekly template, changed days and running plans."""

import uuid
from datetime import date, datetime
from typing import Literal, Self

from pydantic import (
    Field,
    model_validator,
)

from deadbug_api.schemas.common import ApiModel

ScheduleKind = Literal["workout", "running", "cycling"]


class PlannedFields(ApiModel):
    """What's planned: a workout, or a run or ride with an optional target."""

    kind: ScheduleKind
    workout_id: uuid.UUID | None = Field(None, description="Any version; needed for a workout")
    target_distance_m: float | None = Field(None, gt=0)
    target_duration_s: int | None = Field(None, gt=0, le=7 * 24 * 3600)

    @model_validator(mode="after")
    def _matches_kind(self) -> Self:
        if (self.kind == "workout") != (self.workout_id is not None):
            raise ValueError("A workout needs a workout_id; a run or ride has none")
        if self.kind == "workout" and (self.target_distance_m or self.target_duration_s):
            raise ValueError("Only runs and rides have a target")
        if self.target_distance_m and self.target_duration_s:
            raise ValueError("A target is a distance or a time, not both")
        return self


class ScheduledWorkout(ApiModel):
    """The workout a slot or item names, as its current version."""

    id: uuid.UUID = Field(description="The current version, to start")
    name: str
    version_ids: list[uuid.UUID] = Field(
        description="Every version, for matching finished sessions to it"
    )
    archived: bool


class SlotIn(PlannedFields):
    weekday: int = Field(ge=0, le=6, description="0 = Monday … 6 = Sunday")


class SlotOut(SlotIn):
    id: uuid.UUID
    position: int
    active_from: date
    active_until: date | None
    workout: ScheduledWorkout | None = Field(description="None if it was deleted")
    workout_version_ids: list[uuid.UUID] = Field(
        [],
        description="Every version of the workout named, a deleted one's included, so a "
        "session of any of them counts. Empty for a run or ride.",
    )


class TemplateIn(ApiModel):
    starting: date = Field(description="Your today: the new template applies from this day")
    slots: list[SlotIn] = Field(max_length=100)
    base: datetime | None = Field(
        None,
        description="The schedule's template_version this was edited from; refused with "
        "409 stale_version if the template has changed since. Leave out to skip the check.",
    )


class TemplateOut(ApiModel):
    slots: list[SlotOut] = Field(description="Template slots in force on or after `starting`")
    template_version: datetime | None = Field(
        description="The template's version now; send it back as `base` next time"
    )


class ItemIn(PlannedFields):
    slot_id: uuid.UUID | None = None
    run_item_id: uuid.UUID | None = Field(None, description="The running plan item it came from")
    skipped: bool = False
    moved_to: date | None = None
    moved_from: date | None = None
    dismissed: bool = False

    @model_validator(mode="after")
    def _skipped_or_moved(self) -> Self:
        if self.skipped and self.moved_to:
            raise ValueError("An item is skipped or moved, not both")
        return self


class ItemOut(ItemIn):
    id: uuid.UUID
    workout: ScheduledWorkout | None = Field(description="None if it was deleted")
    workout_version_ids: list[uuid.UUID] = Field(
        [],
        description="Every version of the workout named, a deleted one's included, so a "
        "session of any of them counts. Empty for a run or ride.",
    )


class DayIn(ApiModel):
    date: date
    items: list[ItemIn] | None = Field(
        max_length=50, description="The day's items, in order; null to follow the template again"
    )


class DayOut(ApiModel):
    date: date
    items: list[ItemOut]


class DaysIn(ApiModel):
    days: list[DayIn] = Field(min_length=1, max_length=60)


class RunItemIn(ApiModel):
    """A run or ride on one day of one week of a running plan."""

    week: int = Field(ge=0, le=103, description="0 = the plan's first week")
    weekday: int = Field(ge=0, le=6, description="0 = Sunday … 6 = Saturday")
    kind: Literal["running", "cycling"]
    target_distance_m: float | None = Field(None, gt=0)
    target_duration_s: int | None = Field(None, gt=0, le=7 * 24 * 3600)

    @model_validator(mode="after")
    def _one_target(self) -> Self:
        if self.target_distance_m and self.target_duration_s:
            raise ValueError("A target is a distance or a time, not both")
        return self


class RunItemOut(RunItemIn):
    id: uuid.UUID
    position: int
    active_from: date
    active_until: date | None


class RunPlanIn(ApiModel):
    starting: date = Field(
        description="Your today: changes apply from this day; earlier days keep the old plan"
    )
    name: str = Field(min_length=1, max_length=100)
    starts_on: date = Field(description="A Sunday")
    weeks: int = Field(ge=1, le=104)
    items: list[RunItemIn] = Field(max_length=2000)
    base: datetime | None = Field(
        None,
        description="The plan's version this was edited from; refused with 409 "
        "stale_version if the plan has changed since. Leave out for a new plan or to skip "
        "the check.",
    )

    @model_validator(mode="after")
    def _fits(self) -> Self:
        if self.starts_on.weekday() != 6:
            raise ValueError("A plan starts on a Sunday")
        if any(i.week >= self.weeks for i in self.items):
            raise ValueError("An item is after the plan's last week")
        return self


class RunPlanOut(ApiModel):
    id: uuid.UUID
    version: datetime = Field(description="Changes with every save; send it back as `base`")
    name: str
    starts_on: date
    weeks: int
    items: list[RunItemOut] = Field(
        description="Every version, with the days each applies; order by week, weekday"
    )


class Schedule(ApiModel):
    slots: list[SlotOut] = Field(description="Template slots in force on or after `from`")
    days: list[DayOut] = Field(description="Days changed by hand, on or after `from`")
    run_plans: list[RunPlanOut] = Field(default=[], description="Every running plan")
    template_version: datetime | None = Field(
        None,
        description="Changes with every template save; send it back as `base`. "
        "None before the first one.",
    )
