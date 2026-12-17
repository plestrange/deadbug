"""ten-second get ready

Get ready before a timed hold, and switching sides (which now takes as long),
default to 10 seconds instead of 5. Accounts still on the old default of 5 move
to 10; a different choice is kept.

Revision ID: e7a3c5f1b8d2
Revises: d4f8b2a6c9e1
Create Date: 2026-12-12 11:00:00

"""

from collections.abc import Sequence

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "e7a3c5f1b8d2"
down_revision: str | Sequence[str] | None = "d4f8b2a6c9e1"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

COLUMNS = ("default_lead_in_s", "default_switch_sides_s")


def upgrade() -> None:
    for column in COLUMNS:
        op.alter_column("users", column, server_default="10")
        # column is from COLUMNS above, not input.
        op.execute(f"UPDATE users SET {column} = 10 WHERE {column} = 5")  # noqa: S608


def downgrade() -> None:
    for column in COLUMNS:
        op.alter_column("users", column, server_default="5")
