"""rep maxes

Maxes added by hand, for a lift's rep-max table. Ones from logged sets aren't stored.

Revision ID: a8c3e1f5d2b6
Revises: 7d2e5b9c1a43
Create Date: 2026-12-10 12:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "a8c3e1f5d2b6"
down_revision: str | Sequence[str] | None = "7d2e5b9c1a43"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

WEIGHT_UNIT = postgresql.ENUM("kg", "lb", name="weight_unit", create_type=False)


def upgrade() -> None:
    op.create_table(
        "rep_maxes",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("exercise_id", sa.UUID(), nullable=False),
        sa.Column("resistance", sa.Text(), nullable=True),
        sa.Column("reps", sa.Integer(), nullable=False),
        sa.Column("weight_kg", sa.Numeric(9, 4), nullable=False),
        sa.Column("weight_unit", WEIGHT_UNIT, nullable=False),
        sa.Column("achieved_on", sa.Date(), nullable=False),
        sa.Column("id", sa.UUID(), server_default=sa.text("gen_random_uuid()"), nullable=False),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True),
        sa.CheckConstraint("reps BETWEEN 1 AND 20", name=op.f("ck_rep_maxes_reps_in_table")),
        sa.CheckConstraint("weight_kg > 0", name=op.f("ck_rep_maxes_weight_positive")),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], name=op.f("fk_rep_maxes_user_id_users")),
        sa.ForeignKeyConstraint(
            ["exercise_id"], ["exercises.id"], name=op.f("fk_rep_maxes_exercise_id_exercises")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_rep_maxes")),
    )
    op.create_index(
        "ix_rep_maxes_user_id_exercise_id", "rep_maxes", ["user_id", "exercise_id"], unique=False
    )
    op.create_index(op.f("ix_rep_maxes_exercise_id"), "rep_maxes", ["exercise_id"], unique=False)


def downgrade() -> None:
    op.drop_table("rep_maxes")
