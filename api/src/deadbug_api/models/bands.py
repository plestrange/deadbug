import uuid

from sqlalchemy import CheckConstraint, ForeignKey, Index, Text, text
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk

# The colours a band can be; the app draws each one. Its name is the colour.
BAND_COLOURS = (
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
)


class BandKind(UUIDPk, Timestamps, Base):
    """A set of resistance bands, e.g. mini loops. Colours only rank within one set."""

    __tablename__ = "band_kinds"
    __table_args__ = (
        Index(
            "uq_band_kinds_user_id_name",
            "user_id",
            text("lower(name)"),
            unique=True,
            postgresql_where=LIVE,
        ),
        CheckConstraint("name <> ''", name="name_not_empty"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(Text)
    position: Mapped[int]


class Band(UUIDPk, Timestamps, Base):
    """One band in a set, lightest first. A removed band is soft-deleted: sets logged
    with it still show its colour."""

    __tablename__ = "bands"
    __table_args__ = (
        CheckConstraint(
            "colour IN (" + ", ".join(f"'{c}'" for c in BAND_COLOURS) + ")",
            name="colour_known",
        ),
        CheckConstraint("note <> ''", name="note_not_empty"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    kind_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("band_kinds.id"), index=True)
    colour: Mapped[str] = mapped_column(Text)
    note: Mapped[str | None] = mapped_column(Text)  # e.g. "long"
    position: Mapped[int]
