from sqlalchemy import CheckConstraint, Double, ForeignKey, Index, Text, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk


class Loop(UUIDPk, Timestamps, Base):
    """A route you run again and again. Its points never change once saved, so every time
    on a loop is for the same route; a changed route is a new loop."""

    __tablename__ = "loops"
    __table_args__ = (
        Index(
            "uq_loops_user_id_name",
            "user_id",
            text("lower(name)"),
            unique=True,
            postgresql_where=LIVE,
        ),
        CheckConstraint("distance_m > 0", name="distance_positive"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    name: Mapped[str] = mapped_column(Text)
    # Worked out from the file's points on the device, or corrected by hand.
    distance_m: Mapped[float] = mapped_column(Double)
    # [[latitude, longitude], ...]
    points: Mapped[list[list[float]]] = mapped_column(JSONB)
