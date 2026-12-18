"""Sessions: workouts as performed. Written on the phone and uploaded as whole snapshots."""

import uuid
from datetime import datetime
from decimal import Decimal
from typing import Annotated, Self

from pydantic import (
    Field,
    PlainSerializer,
    model_validator,
)

from deadbug_api.models.enums import (
    BlockFlow,
    SessionExerciseStatus,
    SessionStatus,
    Side,
    Sides,
    WeightUnit,
)
from deadbug_api.schemas.common import (
    LIST_MAX,
    NAME_MAX,
    SETS_MAX,
    TEXT_MAX,
    ApiModel,
    NonNegative,
    Resistance,
    Weight,
)
from deadbug_api.schemas.exercises import LastTime


def _weight_pair(weight: Decimal | None, unit: WeightUnit | None, what: str) -> None:
    if (weight is None) != (unit is None):
        raise ValueError(f"{what} and its unit go together")


class SessionExerciseFields(ApiModel):
    """An exercise as it will be (or was) done today, with every timer setting resolved."""

    exercise_id: uuid.UUID
    position: NonNegative
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    tracks_band: bool = False
    band_kind_id: uuid.UUID | None = Field(None, description="Which bands to choose from")
    target_reps: NonNegative | None = None
    target_reps_max: NonNegative | None = None
    target_duration_s: NonNegative | None = None
    target_weight: Weight | None = None
    target_weight_unit: WeightUnit | None = None
    target_band_id: uuid.UUID | None = None
    resistance: Resistance | None = Field(None, description="In use now; each set logs its own")
    sides: Sides
    lead_in_s: NonNegative
    switch_sides_s: NonNegative
    rest_after_exercise_s: NonNegative
    notes: str | None = Field(None, max_length=TEXT_MAX)

    @model_validator(mode="after")
    def _checks(self) -> Self:
        _weight_pair(self.target_weight, self.target_weight_unit, "target_weight")
        if self.target_reps_max is not None and (
            self.target_reps is None or self.target_reps_max < self.target_reps
        ):
            raise ValueError("target_reps_max needs a target_reps no larger than it")
        return self


class SessionBlockFields(ApiModel):
    position: NonNegative
    name: str = Field(min_length=1, max_length=NAME_MAX)
    flow: BlockFlow
    rounds: int = Field(ge=1)
    rest_between_rounds_s: NonNegative
    rest_after_block_s: NonNegative


class TemplateExercise(SessionExerciseFields):
    notes: str | None = None  # without the input limit; see BandOut
    source_block_exercise_id: uuid.UUID
    exercise_name: str
    resistances: list[Resistance] = Field([], description="What it can be done with")
    last: LastTime | None = Field(
        description="Your most recent set of this exercise, with the resistance it starts with"
    )
    lasts: dict[str, LastTime] = Field(
        {}, description='Your most recent set with each resistance; "" without one'
    )


class TemplateBlock(SessionBlockFields):
    name: str  # without the input limit; see BandOut
    source_block_id: uuid.UUID
    exercises: list[TemplateExercise]


class SessionTemplate(ApiModel):
    """A workout version ready to run: the phone caches it and copies it into a new
    session, generating its own IDs, so a workout can start without signal."""

    workout_id: uuid.UUID
    name: str
    default_weight_unit: WeightUnit = Field(description="For weights with no unit history")
    # For an exercise added during the workout, which has no plan to resolve from.
    default_lead_in_s: int
    default_switch_sides_s: int
    default_rest_after_exercise_s: int
    blocks: list[TemplateBlock]


class SetLogIn(ApiModel):
    id: uuid.UUID
    round: int = Field(ge=1)
    side: Side | None = None
    reps: NonNegative | None = None
    duration_s: NonNegative | None = None
    weight: Weight | None = Field(None, description="In weight_unit, as entered")
    weight_unit: WeightUnit | None = None
    band_id: uuid.UUID | None = None
    resistance: Resistance | None = None
    completed_at: datetime

    @model_validator(mode="after")
    def _checks(self) -> Self:
        _weight_pair(self.weight, self.weight_unit, "weight")
        if self.weight is not None and self.weight < 0 and self.resistance != "loaded_bodyweight":
            raise ValueError("Only a bodyweight lift can have a weight below zero")
        return self


class SessionExerciseIn(SessionExerciseFields):
    id: uuid.UUID
    source_block_exercise_id: uuid.UUID | None = None
    status: SessionExerciseStatus = SessionExerciseStatus.pending
    replaces_session_exercise_id: uuid.UUID | None = None
    first_round: int = Field(
        1, ge=1, description="Added partway through a circuit: it joins from this round on"
    )
    sets: list[SetLogIn] = Field([], max_length=SETS_MAX)


class SessionBlockIn(SessionBlockFields):
    id: uuid.UUID
    source_block_id: uuid.UUID | None = None
    exercises: list[SessionExerciseIn] = Field([], max_length=LIST_MAX)


class SessionIn(ApiModel):
    """The whole session as the phone has it now. Uploading it again is harmless."""

    workout_id: uuid.UUID | None = None
    name: str = Field(min_length=1, max_length=NAME_MAX)
    status: SessionStatus
    started_at: datetime
    ended_at: datetime | None = None
    resume_session_exercise_id: uuid.UUID | None = None
    resume_round: int | None = Field(None, ge=1)
    resume_side: Side | None = None
    notes: str | None = Field(None, max_length=TEXT_MAX)
    blocks: list[SessionBlockIn] = Field([], max_length=LIST_MAX)
    base_revision: int | None = Field(
        None,
        description="The revision this device last had. If another device has saved since,"
        " the save is refused with 412 and this device should reload the session.",
    )
    device_id: str | None = Field(None, max_length=64, description="Stays the same per install")


class SetLogOut(SetLogIn):
    weight_kg: Annotated[Decimal, PlainSerializer(float, return_type=float)] | None


class SessionExerciseOut(SessionExerciseIn):
    notes: str | None = None  # without the input limit; see BandOut
    exercise_name: str
    resistances: list[Resistance] = []
    # Narrows the base's item type; only ever a response, never changed.
    sets: list[SetLogOut]  # type: ignore[assignment]


class SessionBlockOut(SessionBlockIn):
    name: str  # without the input limit; see BandOut
    # Narrows the base's item type; only ever a response, never changed.
    exercises: list[SessionExerciseOut]  # type: ignore[assignment]


class SessionOut(SessionIn):
    name: str  # without the input limits; see BandOut
    notes: str | None = None
    id: uuid.UUID
    # Narrows the base's item type; only ever a response, never changed.
    blocks: list[SessionBlockOut]  # type: ignore[assignment]
    revision: int = Field(description="Goes up with every save")
    base_revision: int | None = Field(None, exclude=True)
    device_id: str | None = Field(None, exclude=True)


class SessionExerciseResume(SessionExerciseOut):
    lasts: dict[str, LastTime] = Field(
        description="Before this session: your latest set with each resistance"
    )
    last: LastTime | None = Field(description="The one for the resistance in use")


class SessionBlockResume(SessionBlockOut):
    # Narrows the base's item type; only ever a response, never changed.
    exercises: list[SessionExerciseResume]  # type: ignore[assignment]


class SessionResume(SessionOut):
    """A session to carry on with on another device: what the device that started it
    kept from the template besides the session itself."""

    default_weight_unit: WeightUnit
    default_lead_in_s: int
    default_switch_sides_s: int
    default_rest_after_exercise_s: int
    # Narrows the base's item type; only ever a response, never changed.
    blocks: list[SessionBlockResume]  # type: ignore[assignment]


class SessionSummary(ApiModel):
    id: uuid.UUID
    workout_id: uuid.UUID | None
    name: str
    status: SessionStatus
    started_at: datetime
    ended_at: datetime | None
    revision: int
    exercise_count: int = Field(description="Not counting swapped-out exercises")
    exercises_done: int
    rounds_planned: int = Field(
        description="Each exercise once per round, skipped ones included: the plan's size"
    )
    rounds_done: int = Field(
        description="Rounds of an exercise with every side logged: how much of the plan was done"
    )
    cardio: bool = Field(
        description="An exercise tracks distance (running, biking): its time is worth showing"
    )
