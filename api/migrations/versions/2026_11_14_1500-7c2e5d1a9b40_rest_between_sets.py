"""rest between sets

Straight-sets blocks get their own account default rest between sets (2:30), since
heavier lifts rest longer than a circuit's rounds. Circuits keep
default_rest_between_rounds_s.

Revision ID: 7c2e5d1a9b40
Revises: 589b2e63702a
Create Date: 2026-11-14 15:00:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "7c2e5d1a9b40"
down_revision: str | Sequence[str] | None = "589b2e63702a"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column(
            "default_rest_between_sets_s", sa.Integer(), server_default="150", nullable=False
        ),
    )
    op.create_check_constraint(
        op.f("ck_users_default_rest_between_sets_not_negative"),
        "users",
        "default_rest_between_sets_s >= 0",
    )


def downgrade() -> None:
    op.drop_constraint(
        op.f("ck_users_default_rest_between_sets_not_negative"), "users", type_="check"
    )
    op.drop_column("users", "default_rest_between_sets_s")
