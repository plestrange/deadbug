"""resistances

What an exercise can be done with, exercises merged because only that differed, and what
each workout entry and set was done with. Only adds columns: the built-in exercises change
when the library is imported again.

Revision ID: 9a4e7c30d51b
Revises: 5c1d2a7e9b40
Create Date: 2026-12-07 18:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "9a4e7c30d51b"
down_revision: str | Sequence[str] | None = "5c1d2a7e9b40"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

KNOWN = "'bodyweight', 'dumbbell', 'kettlebell', 'band', 'plate', 'medicine_ball', 'weight'"
CHECKS = {
    "resistances_known": f"resistances <@ ARRAY[{KNOWN}]",
    "default_resistance_known": f"default_resistance IN ({KNOWN})",
    "default_resistance_offered": "resistances = '{}' OR (default_resistance IS NOT NULL"
    " AND default_resistance = ANY (resistances))",
    "not_merged_into_itself": "merged_into_id <> id",
    "merged_has_resistance": "merged_into_id IS NULL OR default_resistance IS NOT NULL",
}


def upgrade() -> None:
    """Upgrade schema."""
    op.add_column(
        "exercises",
        sa.Column("resistances", postgresql.ARRAY(sa.Text()), server_default="{}", nullable=False),
    )
    op.add_column("exercises", sa.Column("default_resistance", sa.Text(), nullable=True))
    op.add_column("exercises", sa.Column("merged_into_id", sa.UUID(), nullable=True))
    op.add_column("exercises", sa.Column("link_group", sa.Text(), nullable=True))
    op.create_index(op.f("ix_exercises_merged_into_id"), "exercises", ["merged_into_id"])
    op.create_foreign_key(
        op.f("fk_exercises_merged_into_id_exercises"),
        "exercises",
        "exercises",
        ["merged_into_id"],
        ["id"],
    )
    for name, rule in CHECKS.items():
        op.create_check_constraint(op.f(f"ck_exercises_{name}"), "exercises", rule)
    op.drop_constraint(op.f("ck_exercises_band_or_weight"), "exercises", type_="check")
    op.create_check_constraint(
        op.f("ck_exercises_band_or_weight"),
        "exercises",
        "band_kind_id IS NULL OR NOT tracks_weight OR resistances <> '{}'",
    )
    for table in ("block_exercises", "session_exercises", "set_logs"):
        op.add_column(table, sa.Column("resistance", sa.Text(), nullable=True))


def downgrade() -> None:
    """Downgrade schema."""
    for table in ("set_logs", "session_exercises", "block_exercises"):
        op.drop_column(table, "resistance")
    # A set of bands and a weight can't go together without resistances: keep the bands.
    op.execute("UPDATE exercises SET tracks_weight = false WHERE band_kind_id IS NOT NULL")
    op.drop_constraint(op.f("ck_exercises_band_or_weight"), "exercises", type_="check")
    op.create_check_constraint(
        op.f("ck_exercises_band_or_weight"),
        "exercises",
        "band_kind_id IS NULL OR NOT tracks_weight",
    )
    for name in CHECKS:
        op.drop_constraint(op.f(f"ck_exercises_{name}"), "exercises", type_="check")
    op.drop_constraint(
        op.f("fk_exercises_merged_into_id_exercises"), "exercises", type_="foreignkey"
    )
    op.drop_index(op.f("ix_exercises_merged_into_id"), table_name="exercises")
    for column in ("link_group", "merged_into_id", "default_resistance", "resistances"):
        op.drop_column("exercises", column)
