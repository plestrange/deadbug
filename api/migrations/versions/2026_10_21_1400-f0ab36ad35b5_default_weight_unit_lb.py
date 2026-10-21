"""default weight unit lb

New accounts start in pounds. Accounts still on the old default (kg) move to lb too:
until now there was no way to choose a unit in the app, so kg was never a choice.

Revision ID: f0ab36ad35b5
Revises: 1daa62718829
Create Date: 2026-10-21 14:00:00

"""

from collections.abc import Sequence

from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "f0ab36ad35b5"
down_revision: str | Sequence[str] | None = "1daa62718829"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

WEIGHT_UNIT = postgresql.ENUM("kg", "lb", name="weight_unit", create_type=False)


def upgrade() -> None:
    op.alter_column(
        "users", "default_weight_unit", existing_type=WEIGHT_UNIT, server_default="lb"
    )
    op.execute("UPDATE users SET default_weight_unit = 'lb' WHERE default_weight_unit = 'kg'")


def downgrade() -> None:
    # Only the default goes back; accounts keep the unit they have.
    op.alter_column(
        "users", "default_weight_unit", existing_type=WEIGHT_UNIT, server_default="kg"
    )
