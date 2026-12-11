"""loaded bodyweight

A new resistance: bodyweight with weight added or, below zero, assistance.

Revision ID: c6e2a7d94f15
Revises: b91d4c7e0f38
Create Date: 2026-12-11 10:00:00

"""

from collections.abc import Sequence

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "c6e2a7d94f15"
down_revision: str | Sequence[str] | None = "b91d4c7e0f38"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

OLD = ("bodyweight", "dumbbell", "kettlebell", "band", "plate", "medicine_ball", "weight")
NEW = (*OLD, "loaded_bodyweight")
LOADED = "coalesce(resistance, '') = 'loaded_bodyweight'"


def _check(table: str, name: str, condition: str) -> None:
    op.drop_constraint(op.f(f"ck_{table}_{name}"), table, type_="check")
    op.create_check_constraint(op.f(f"ck_{table}_{name}"), table, condition)


def _known(resistances: tuple[str, ...]) -> None:
    known = ", ".join(f"'{r}'" for r in resistances)
    _check("exercises", "resistances_known", f"resistances <@ ARRAY[{known}]")
    _check("exercises", "default_resistance_known", f"default_resistance IN ({known})")


def upgrade() -> None:
    _known(NEW)
    _check("set_logs", "weight_not_negative", f"weight_kg >= 0 OR {LOADED}")
    _check("rep_maxes", "weight_positive", f"weight_kg > 0 OR {LOADED}")
    # A target stays when a workout switches to something else, so nothing to check it by.
    for table in ("block_exercises", "session_exercises"):
        op.drop_constraint(op.f(f"ck_{table}_target_weight_not_negative"), table, type_="check")


def downgrade() -> None:
    _known(OLD)
    _check("set_logs", "weight_not_negative", "weight_kg >= 0")
    _check("rep_maxes", "weight_positive", "weight_kg > 0")
    for table in ("block_exercises", "session_exercises"):
        op.create_check_constraint(
            op.f(f"ck_{table}_target_weight_not_negative"), table, "target_weight_kg >= 0"
        )
