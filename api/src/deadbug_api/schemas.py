"""Request and response bodies."""

import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Annotated, Literal, Self

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    PlainSerializer,
    ValidationInfo,
    field_validator,
    model_validator,
)

from deadbug_api.models.enums import (
    BlockFlow,
    DistanceUnit,
    SessionExerciseStatus,
    SessionStatus,
    Side,
    Sides,
    WeightUnit,
)


class ApiModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


NonNegative = Annotated[int, Field(ge=0)]

# Limits on what one request can hold, far above any real use, so a bug or a misused account
# can't fill the database. Most lists also have their own.
NAME_MAX = 200  # a name or a short label
TEXT_MAX = 20_000  # notes, descriptions, instructions
HEART_RATE_MAX = 20_000  # readings kept for an imported activity
LIST_MAX = 200  # blocks, exercises, bands
SETS_MAX = 1_000  # one exercise's sets in a session
Name = Annotated[str, Field(max_length=NAME_MAX)]
# A weight as people enter it: up to 2 decimals, sent and returned as a JSON number. Below
# zero is assistance, only on a bodyweight lift (loaded_bodyweight).
Weight = Annotated[
    Decimal,
    Field(gt=-100_000, lt=100_000, max_digits=7, decimal_places=2),
    PlainSerializer(float, return_type=float),
]

# What an exercise is done with; see deadbug_api.resistance.
Resistance = Literal[
    "bodyweight",
    "dumbbell",
    "kettlebell",
    "band",
    "plate",
    "medicine_ball",
    "weight",
    "loaded_bodyweight",
]

# Exercises


class LastTime(ApiModel):
    """Your most recent logged set of an exercise, for pre-filling a new one."""

    reps: int | None
    duration_s: int | None
    weight: Weight | None
    weight_unit: WeightUnit | None
    band_id: uuid.UUID | None = None
    completed_at: datetime


class ExerciseSummary(ApiModel):
    id: uuid.UUID
    name: str
    custom: bool
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    band_kind_id: uuid.UUID | None = Field(description="Done with a band from this set")
    band_assists: bool = Field(description="The band helps, so a lighter one is progress")
    default_sides: Sides
    resistances: list[Resistance] = Field(description="What it can be done with; often empty")
    default_resistance: Resistance | None
    link_group: str | None = Field(
        description="Shared with the same movement on other equipment, to offer first in Swap"
    )
    also_known_as: list[str] = Field([], description="Names of exercises merged into this one")
    lasts: dict[str, LastTime] = Field(
        {}, description='Your most recent set with each resistance; "" without one'
    )
    equipment: str | None
    muscles: list[str]


class ExerciseVersion(ApiModel):
    """How to do it with another resistance, from an exercise merged into this one."""

    name: str
    resistance: Resistance
    instructions: str | None


class Exercise(ExerciseSummary):
    versions: list[ExerciseVersion] = []
    description: str | None
    instructions: str | None
    based_on_exercise_id: uuid.UUID | None
    note: str | None = Field(description="Your personal note on this exercise")


class ExerciseCreate(ApiModel):
    id: uuid.UUID | None = Field(None, description="Generated on the device; optional")
    name: str = Field(min_length=1, max_length=NAME_MAX)
    description: str | None = Field(None, max_length=TEXT_MAX)
    instructions: str | None = Field(None, max_length=TEXT_MAX)
    tracks_reps: bool = True
    tracks_duration: bool = False
    tracks_weight: bool = False
    tracks_distance: bool = False
    band_kind_id: uuid.UUID | None = None
    band_assists: bool = False
    default_sides: Sides = Sides.both_together
    resistances: list[Resistance] = []
    default_resistance: Resistance | None = Field(None, description="Defaults to the first")
    equipment: str | None = Field(None, max_length=NAME_MAX)
    muscles: list[Name] = Field([], max_length=50)


class ExerciseUpdate(ApiModel):
    """Only the fields you send are changed."""

    name: str | None = Field(None, min_length=1, max_length=NAME_MAX)
    description: str | None = Field(None, max_length=TEXT_MAX)
    instructions: str | None = Field(None, max_length=TEXT_MAX)
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    band_kind_id: uuid.UUID | None = None
    band_assists: bool | None = None
    default_sides: Sides | None = None
    resistances: list[Resistance] | None = None
    default_resistance: Resistance | None = None
    equipment: str | None = Field(None, max_length=NAME_MAX)
    muscles: list[Name] | None = Field(None, max_length=50)


class ExerciseDuplicate(ApiModel):
    id: uuid.UUID | None = None
    name: str | None = Field(
        None, min_length=1, max_length=NAME_MAX, description="Defaults to the original's name"
    )


class NoteBody(ApiModel):
    note: str = Field(min_length=1, max_length=TEXT_MAX)


# Workout plans


class BlockExerciseIn(ApiModel):
    """One exercise in a block. Leave tracks_* or sides out to copy the exercise's defaults."""

    exercise_id: uuid.UUID
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    tracks_band: bool | None = None
    target_reps: NonNegative | None = None
    target_reps_max: NonNegative | None = None
    target_duration_s: NonNegative | None = None
    target_weight: Weight | None = Field(None, description="In target_weight_unit")
    target_weight_unit: WeightUnit | None = None
    target_band_id: uuid.UUID | None = None
    resistance: Resistance | None = Field(
        None, description="What to start with; decides whether it has a weight or a band"
    )
    sides: Sides | None = None
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    notes: str | None = Field(None, max_length=TEXT_MAX)

    @model_validator(mode="after")
    def _weight_has_unit(self) -> Self:
        if (self.target_weight is None) != (self.target_weight_unit is None):
            raise ValueError("target_weight and target_weight_unit go together")
        return self

    @model_validator(mode="after")
    def _rep_range(self) -> Self:
        if self.target_reps_max is not None and (
            self.target_reps is None or self.target_reps_max < self.target_reps
        ):
            raise ValueError("target_reps_max needs a target_reps no larger than it")
        return self


# Folders


class FolderIn(ApiModel):
    name: str = Field(min_length=1, max_length=60)

    @field_validator("name")
    @classmethod
    def _trimmed(cls, name: str) -> str:
        name = " ".join(name.split())
        if not name:
            raise ValueError("A folder needs a name")
        return name


class FolderOut(ApiModel):
    id: uuid.UUID
    name: str


class FolderMove(ApiModel):
    """Which folder to list it in; null for none."""

    folder_id: uuid.UUID | None


class BlockIn(ApiModel):
    """A block's full contents.

    - No id: a new block.
    - id of the block's current version: keep it if nothing changed, otherwise save a new
      version, which also updates every other workout that uses it.
    - id with fork: a new, independent block based on that one; the original is untouched.
    """

    id: uuid.UUID | None = None
    fork: bool = False
    name: str = Field(min_length=1, max_length=NAME_MAX)
    flow: BlockFlow
    rounds: int = Field(1, ge=1)
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    rest_between_rounds_s_override: NonNegative | None = None
    folder_id: uuid.UUID | None = Field(
        None, description="Leave out to keep the block's folder; null for none"
    )
    exercises: list[BlockExerciseIn] = Field([], max_length=LIST_MAX)

    @model_validator(mode="after")
    def _fork_needs_id(self) -> Self:
        if self.fork and self.id is None:
            raise ValueError("fork needs the id of the block to fork")
        return self


class PlacementIn(ApiModel):
    block: BlockIn
    rounds_override: int | None = Field(None, ge=1)
    rest_after_block_s_override: NonNegative | None = None


class WorkoutIn(ApiModel):
    id: uuid.UUID | None = Field(None, description="For a new workout: generated on the device")
    name: str = Field(min_length=1, max_length=NAME_MAX)
    notes: str | None = Field(None, max_length=TEXT_MAX)
    folder_id: uuid.UUID | None = Field(
        None, description="Leave out to keep the workout's folder; null for none"
    )
    blocks: list[PlacementIn] = Field([], max_length=LIST_MAX)


class WorkoutRef(ApiModel):
    id: uuid.UUID
    name: str


class BlockExerciseOut(ApiModel):
    id: uuid.UUID
    exercise_id: uuid.UUID
    exercise_name: str
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    tracks_band: bool
    band_kind_id: uuid.UUID | None = Field(description="The exercise's set of bands")
    target_reps: int | None
    target_reps_max: int | None
    target_duration_s: int | None
    target_weight: Weight | None = Field(description="In target_weight_unit, as entered")
    target_weight_unit: WeightUnit | None
    target_weight_kg: Annotated[Decimal, PlainSerializer(float, return_type=float)] | None
    target_band_id: uuid.UUID | None
    resistance: Resistance | None
    resistances: list[Resistance] = Field(description="What the exercise can be done with")
    sides: Sides
    lead_in_s_override: int | None
    switch_sides_s_override: int | None
    rest_after_exercise_s_override: int | None
    notes: str | None


class BlockOut(ApiModel):
    id: uuid.UUID
    name: str
    flow: BlockFlow
    rounds: int
    lead_in_s_override: int | None
    switch_sides_s_override: int | None
    rest_after_exercise_s_override: int | None
    rest_between_rounds_s_override: int | None
    is_current: bool
    superseded_by: uuid.UUID | None = Field(
        description="The next version, once this one has been edited"
    )
    based_on_block_id: uuid.UUID | None
    folder: FolderOut | None
    used_in: list[WorkoutRef] = Field(description="Current workouts that use this version")
    exercises: list[BlockExerciseOut]


class PlacementOut(ApiModel):
    id: uuid.UUID
    rounds_override: int | None
    rest_after_block_s_override: int | None
    block: BlockOut


class WorkoutOut(ApiModel):
    id: uuid.UUID
    name: str
    notes: str | None
    is_current: bool
    superseded_by: uuid.UUID | None
    archived_at: datetime | None
    created_at: datetime
    folder: FolderOut | None
    blocks: list[PlacementOut]


class WorkoutSummary(ApiModel):
    id: uuid.UUID
    name: str
    notes: str | None
    archived_at: datetime | None
    created_at: datetime
    folder: FolderOut | None


# Account


Pounds = Annotated[float, Field(gt=0, le=1000)]


class WeightSettings(ApiModel):
    """Your gym's bars and plates, in lb, and where dumbbells go from 2.5 to 5 lb apart."""

    bars: list[Pounds] = Field(min_length=1, max_length=20, description="The usual one first")
    plates: list[Pounds] = Field(min_length=1, max_length=20)
    dumbbell_switch: Pounds


class Me(ApiModel):
    id: str
    email: str | None
    display_name: str | None
    default_weight_unit: WeightUnit
    default_distance_unit: DistanceUnit
    default_lead_in_s: int
    default_switch_sides_s: int
    default_rest_after_exercise_s: int
    default_rest_between_rounds_s: int
    default_rest_between_sets_s: int
    default_rest_after_block_s: int
    weight_settings: WeightSettings | None = Field(description="Null for the app's defaults")


class MeUpdate(ApiModel):
    """Only the fields you send are changed."""

    display_name: str | None = Field(None, max_length=NAME_MAX)
    default_weight_unit: WeightUnit | None = None
    default_distance_unit: DistanceUnit | None = None
    default_lead_in_s: NonNegative | None = None
    default_switch_sides_s: NonNegative | None = None
    default_rest_after_exercise_s: NonNegative | None = None
    default_rest_between_rounds_s: NonNegative | None = None
    default_rest_between_sets_s: NonNegative | None = None
    default_rest_after_block_s: NonNegative | None = None
    weight_settings: WeightSettings | None = None

    @model_validator(mode="after")
    def _distance_default(self) -> Self:
        if self.default_distance_unit == DistanceUnit.m:
            raise ValueError("default_distance_unit is km or mi")
        return self


# Bands: your sets of resistance bands, each lightest first.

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


# Sessions: workouts as performed. Written on the phone and uploaded as whole snapshots.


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


# Progress


class ProgressPoint(ApiModel):
    """One workout's best set of an exercise."""

    session_id: uuid.UUID
    started_at: datetime
    value: float = Field(
        description="By the exercise's measure: weight (in weight_unit), seconds, reps, or for"
        " a band its place in its set (1 = lightest)"
    )
    band_id: uuid.UUID | None = Field(None, description="Measured by band: the best set's band")
    reps: int | None = Field(
        None, description="Measured by band, or holding each rep: the best set's reps"
    )
    duration_s: int | None = Field(None, description="Measured by band: the best set's hold")
    estimated_1rm: float | None = Field(
        None,
        description="Measured by weight: the best set's estimated one-rep max (Epley), from"
        " sets of 1 to 12 reps; null if none had that many",
    )
    volume: float | None = Field(
        None, description="Measured by weight: weight × reps added up over every set"
    )


class ProgressPointDetail(ProgressPoint):
    sets: list[SetLogOut]


class RepMaxRow(ApiModel):
    """The heaviest weight for this many reps or more, in the line's weight_unit. From a
    logged set (session_id, started_at) or one added by hand (rep_max_id, achieved_on)."""

    reps: int
    weight: float
    session_id: uuid.UUID | None = None
    started_at: datetime | None = None
    rep_max_id: uuid.UUID | None = None
    achieved_on: date | None = None


class ProgressLine(ApiModel):
    """One exercise's progress, or its progress with one resistance."""

    resistance: Resistance | None = None
    measure: Literal["weight", "band", "duration", "reps"]
    weight_unit: WeightUnit | None
    band_assists: bool = Field(False, description="Measured by band: a lighter band is better")
    held: bool = Field(
        False,
        description="Reps with a hold in each (sets with reps and seconds): judged by the hold."
        " An exercise done both ways has a line for each.",
    )
    points: list[ProgressPoint] = Field(description="Oldest first")


class ExerciseProgress(ProgressLine):
    """For an exercise done with several things, each has its own line in `lines`, most
    recently used first; the fields here repeat the first."""

    exercise_id: uuid.UUID
    name: str
    lines: list[ProgressLine] = []


class ProgressLineDetail(ProgressLine):
    # Narrows the base's item type; only ever a response, never changed.
    points: list[ProgressPointDetail]  # type: ignore[assignment]
    rep_maxes: list[RepMaxRow] = Field(
        [], description="Measured by weight: one row per rep count done, fewest reps first"
    )


class ExerciseProgressDetail(ProgressLineDetail):
    exercise_id: uuid.UUID
    name: str
    lines: list[ProgressLineDetail] = []


class RepMaxIn(ApiModel):
    """A max added by hand, for the exercise as shown."""

    exercise_id: uuid.UUID
    resistance: Resistance | None = Field(
        None, description="Required for an exercise with a choice; must be one it offers"
    )
    reps: int = Field(ge=1, le=20)
    weight: Weight = Field(description="Above 0, except on a bodyweight lift")
    weight_unit: WeightUnit
    achieved_on: date


class RepMaxLine(ApiModel):
    resistance: Resistance | None
    weight_unit: WeightUnit
    rep_maxes: list[RepMaxRow] = Field(description="Fewest reps first")


class ExerciseRepMaxes(ApiModel):
    """A lift's rep-max tables, one per thing it's done with."""

    exercise_id: uuid.UUID
    name: str
    latest: date = Field(description="When its most recent max was set, in UTC")
    lines: list[RepMaxLine]


# Activities: runs and rides recorded on a watch, imported from Health Connect.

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


# Schedule (the Plan tab)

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

    @model_validator(mode="after")
    def _fits(self) -> Self:
        if self.starts_on.weekday() != 6:
            raise ValueError("A plan starts on a Sunday")
        if any(i.week >= self.weeks for i in self.items):
            raise ValueError("An item is after the plan's last week")
        return self


class RunPlanOut(ApiModel):
    id: uuid.UUID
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


# The phone's error log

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
