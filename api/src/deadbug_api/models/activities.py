from datetime import datetime
from typing import Any

from sqlalchemy import CheckConstraint, DateTime, Double, ForeignKey, Index, Text, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import Base, Timestamps, UUIDPk


class Activity(UUIDPk, Timestamps, Base):
    """A run or ride recorded elsewhere (a Garmin watch) and imported from Health Connect.

    The phone sends the same activity again on later imports; it's matched on
    source_record_id. Measurements are updated, your feeling, notes and hiding are kept.
    """

    __tablename__ = "activities"
    __table_args__ = (
        # Hidden activities still count, so they aren't imported again.
        Index("uq_activities_user_id_source_record_id", "user_id", "source_record_id", unique=True),
        Index("ix_activities_user_id_started_at", "user_id", text("started_at DESC")),
        CheckConstraint("sport IN ('running', 'cycling', 'walking', 'other')", name="sport_known"),
        CheckConstraint("feeling IN ('great', 'ok', 'tough', 'pain')", name="feeling_known"),
        CheckConstraint("ended_at >= started_at", name="ends_after_start"),
        CheckConstraint(
            "duration_s >= 0 AND (distance_m IS NULL OR distance_m >= 0)",
            name="measures_not_negative",
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    sport: Mapped[str] = mapped_column(Text)
    # Health Connect's record ID: stable across imports.
    source_record_id: Mapped[str] = mapped_column(Text)
    # The app that wrote it, e.g. com.garmin.android.apps.connectmobile.
    source_app: Mapped[str] = mapped_column(Text)
    # That app's own ID: for Garmin Connect, the activity number its links use.
    external_id: Mapped[str | None] = mapped_column(Text)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    # Where it was recorded, so times show as they were there.
    utc_offset_s: Mapped[int | None]
    # Moving time.
    duration_s: Mapped[int]
    distance_m: Mapped[float | None] = mapped_column(Double)
    # Worked out from speed readings because none was recorded.
    distance_estimated: Mapped[bool] = mapped_column(server_default="false")
    # Typed in on an imported one whose distance was estimated; kept on re-import.
    distance_entered: Mapped[bool] = mapped_column(server_default="false")
    elevation_gain_m: Mapped[float | None] = mapped_column(Double)
    calories_kcal: Mapped[int | None]
    heart_rate_avg: Mapped[int | None]
    heart_rate_max: Mapped[int | None]
    # [[seconds from the start, bpm], ...]
    heart_rate: Mapped[list[Any] | None] = mapped_column(JSONB)
    feeling: Mapped[str | None] = mapped_column(Text)
    notes: Mapped[str | None] = mapped_column(Text)
    hidden_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
