"""distance entered

An imported run whose distance was estimated from speed can have its distance typed in;
this marks the ones that were, so importing again keeps it.

Revision ID: c4f81b2e6a97
Revises: 9a4e7c30d51b
Create Date: 2026-12-09 12:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "c4f81b2e6a97"
down_revision: str | Sequence[str] | None = "9a4e7c30d51b"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "activities",
        sa.Column("distance_entered", sa.Boolean(), server_default="false", nullable=False),
    )


def downgrade() -> None:
    op.drop_column("activities", "distance_entered")
