"""session exercise first round

An exercise added partway through a circuit joins from the round you're on, so it has
no steps in the rounds already done. Every existing exercise starts in round 1.

Revision ID: 4fd694dac3e0
Revises: f0ab36ad35b5
Create Date: 2026-10-27 03:27:58.311310

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "4fd694dac3e0"
down_revision: str | Sequence[str] | None = "f0ab36ad35b5"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "session_exercises",
        sa.Column("first_round", sa.Integer(), server_default="1", nullable=False),
    )
    op.create_check_constraint(
        op.f("ck_session_exercises_first_round_positive"), "session_exercises", "first_round >= 1"
    )


def downgrade() -> None:
    op.drop_constraint(
        op.f("ck_session_exercises_first_round_positive"), "session_exercises", type_="check"
    )
    op.drop_column("session_exercises", "first_round")
