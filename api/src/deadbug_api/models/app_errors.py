from datetime import datetime

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Index, Text, text
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import Base, Timestamps, UUIDPk


class AppError(UUIDPk, Timestamps, Base):
    """A line of the phone's error log: an uncaught error, or the app opening.

    The phone uploads its log on its own and sends a line again when it repeats, so
    lines are matched on the phone's own ID and their count and time updated.
    """

    __tablename__ = "app_errors"
    __table_args__ = (
        Index("uq_app_errors_user_id_client_id", "user_id", "client_id", unique=True),
        Index("ix_app_errors_user_id_occurred_at", "user_id", text("occurred_at DESC")),
        CheckConstraint("kind IN ('flutter', 'async', 'opened')", name="kind_known"),
        CheckConstraint("count >= 1", name="count_positive"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    # The phone's ID for the line.
    client_id: Mapped[str] = mapped_column(Text)
    # When it last happened.
    occurred_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    # flutter (building or drawing a screen), async (everything else uncaught), or
    # opened (the app started; its message says where it was last time).
    kind: Mapped[str] = mapped_column(Text)
    message: Mapped[str] = mapped_column(Text)
    # The screen showing at the time.
    route: Mapped[str | None] = mapped_column(Text)
    stack: Mapped[str | None] = mapped_column(Text)
    # How many times in a row it happened.
    count: Mapped[int] = mapped_column(server_default="1")
    # The app build that sent it: CI's run number, null for local builds.
    app_build: Mapped[str | None] = mapped_column(Text)
