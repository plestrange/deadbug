import uuid

from sqlalchemy import ARRAY, CheckConstraint, ForeignKey, Index, Text, text
from sqlalchemy.orm import Mapped, mapped_column, validates

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk
from deadbug_api.models.enums import (
    ExerciseSource,
    MediaKind,
    Sides,
    exercise_source,
    media_kind,
    sides,
)
from deadbug_api.names import exercise_name_key, tidy_exercise_name

# What an exercise can be done with, in the order they're offered. "weight" is added weight,
# e.g. on a belt for pull-ups.
RESISTANCES = (
    "bodyweight",
    "loaded_bodyweight",
    "dumbbell",
    "kettlebell",
    "band",
    "plate",
    "medicine_ball",
    "weight",
)
_KNOWN = ", ".join(f"'{r}'" for r in RESISTANCES)


class Exercise(UUIDPk, Timestamps, Base):
    """A built-in exercise (no owner, read-only) or a user's custom exercise."""

    __tablename__ = "exercises"
    __table_args__ = (
        CheckConstraint("(source = 'custom') = (user_id IS NOT NULL)", name="custom_iff_owned"),
        CheckConstraint("source = 'custom' OR source_ref IS NOT NULL", name="builtin_has_ref"),
        CheckConstraint("name_key <> ''", name="name_key_not_empty"),
        # Bands are your own, so only your own exercises can name a set of them. Without
        # resistances to choose from, it's a band or a weight.
        CheckConstraint("band_kind_id IS NULL OR user_id IS NOT NULL", name="band_only_custom"),
        CheckConstraint(
            "band_kind_id IS NULL OR NOT tracks_weight OR resistances <> '{}'",
            name="band_or_weight",
        ),
        CheckConstraint(f"resistances <@ ARRAY[{_KNOWN}]", name="resistances_known"),
        CheckConstraint(f"default_resistance IN ({_KNOWN})", name="default_resistance_known"),
        CheckConstraint(
            "resistances = '{}' OR (default_resistance IS NOT NULL"
            " AND default_resistance = ANY (resistances))",
            name="default_resistance_offered",
        ),
        CheckConstraint("merged_into_id <> id", name="not_merged_into_itself"),
        CheckConstraint(
            "merged_into_id IS NULL OR default_resistance IS NOT NULL",
            name="merged_has_resistance",
        ),
        # Each source exercise is imported once; re-imports update it.
        Index(
            "uq_exercises_source_source_ref",
            "source",
            "source_ref",
            unique=True,
            postgresql_where=text("source_ref IS NOT NULL AND deleted_at IS NULL"),
        ),
        # Custom names are unique per user, ignoring case, punctuation and plurals.
        Index(
            "uq_exercises_user_id_name_key",
            "user_id",
            "name_key",
            unique=True,
            postgresql_where=text("user_id IS NOT NULL AND deleted_at IS NULL"),
        ),
    )

    user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), index=True)
    based_on_exercise_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("exercises.id"), index=True
    )
    name: Mapped[str] = mapped_column(Text)
    name_key: Mapped[str] = mapped_column(Text)  # set from name; see deadbug_api.names
    description: Mapped[str | None] = mapped_column(Text)
    instructions: Mapped[str | None] = mapped_column(Text)
    tracks_reps: Mapped[bool] = mapped_column(server_default="false")
    tracks_duration: Mapped[bool] = mapped_column(server_default="false")
    tracks_weight: Mapped[bool] = mapped_column(server_default="false")
    tracks_distance: Mapped[bool] = mapped_column(server_default="false")
    # Done with a band from this set; you log which colour.
    band_kind_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("band_kinds.id"), index=True)
    # The band helps (e.g. assisted pull-ups), so a lighter one is progress.
    band_assists: Mapped[bool] = mapped_column(server_default="false")
    default_sides: Mapped[Sides] = mapped_column(sides, server_default="both_together")
    # What it can be done with, and which one to start with; see deadbug_api.resistance.
    resistances: Mapped[list[str]] = mapped_column(ARRAY(Text), server_default="{}")
    default_resistance: Mapped[str | None] = mapped_column(Text)
    # Shown as that exercise instead: only what it's done with (default_resistance) differed.
    merged_into_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("exercises.id"), index=True)
    # The same movement on other equipment (barbell, cable, machine): offered first in Swap.
    link_group: Mapped[str | None] = mapped_column(Text)
    equipment: Mapped[str | None] = mapped_column(Text)
    muscles: Mapped[list[str]] = mapped_column(ARRAY(Text), server_default="{}")
    source: Mapped[ExerciseSource] = mapped_column(exercise_source)
    source_ref: Mapped[str | None] = mapped_column(Text)

    @validates("name")
    def _set_name_key(self, _key: str, name: str) -> str:
        """Names are tidied into one style; see deadbug_api.names."""
        name = tidy_exercise_name(name)
        self.name_key = exercise_name_key(name)
        return name


class ExerciseMedia(UUIDPk, Timestamps, Base):
    __tablename__ = "exercise_media"

    exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("exercises.id"), index=True)
    kind: Mapped[MediaKind] = mapped_column(media_kind)
    url: Mapped[str] = mapped_column(Text)
    position: Mapped[int]
    attribution: Mapped[str | None] = mapped_column(Text)


class ExerciseNote(UUIDPk, Timestamps, Base):
    """A user's personal note on any exercise. One per user per exercise."""

    __tablename__ = "exercise_notes"
    __table_args__ = (
        Index(
            "uq_exercise_notes_user_id_exercise_id",
            "user_id",
            "exercise_id",
            unique=True,
            postgresql_where=LIVE,
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("exercises.id"), index=True)
    note: Mapped[str] = mapped_column(Text)
