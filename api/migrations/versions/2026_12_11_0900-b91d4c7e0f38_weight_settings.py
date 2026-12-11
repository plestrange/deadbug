"""weight settings

Your gym's bars and plates, and where dumbbell steps change. Null means the app's defaults.

Revision ID: b91d4c7e0f38
Revises: a8c3e1f5d2b6
Create Date: 2026-12-11 09:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "b91d4c7e0f38"
down_revision: str | Sequence[str] | None = "a8c3e1f5d2b6"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column("weight_settings", postgresql.JSONB(astext_type=sa.Text()), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("users", "weight_settings")
