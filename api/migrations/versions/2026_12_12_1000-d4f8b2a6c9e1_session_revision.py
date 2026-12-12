"""session revision

Count each save of a session and remember the device that made it, so a device
carrying on from an older copy is told to reload instead of overwriting another
device's sets.

Revision ID: d4f8b2a6c9e1
Revises: c6e2a7d94f15
Create Date: 2026-12-12 10:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "d4f8b2a6c9e1"
down_revision: str | Sequence[str] | None = "c6e2a7d94f15"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "sessions", sa.Column("revision", sa.Integer(), server_default="0", nullable=False)
    )
    op.add_column("sessions", sa.Column("device_id", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("sessions", "device_id")
    op.drop_column("sessions", "revision")
