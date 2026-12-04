"""running plans start on Sunday

Weeks of a running plan now run Sunday to Saturday. Each plan moves its start back a
day to the Sunday before, and its items are renumbered so every run stays on its
date: an item's weekday is the day of the plan's week (0 = Sunday). A run on a
plan's old last day (a Sunday) becomes the first day of an extra week, unless
another plan starts that day.

Revision ID: 5c1d2a7e9b40
Revises: e364397cdf16
Create Date: 2026-12-03 18:00:00

"""

from collections.abc import Sequence

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "5c1d2a7e9b40"
down_revision: str | Sequence[str] | None = "e364397cdf16"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    op.drop_constraint(op.f("ck_run_plans_starts_on_monday"), "run_plans", type_="check")
    op.execute(
        """
        UPDATE run_plan_items
        SET week = (7 * week + weekday + 1) / 7,
            weekday = (7 * week + weekday + 1) % 7
        """
    )
    op.execute("UPDATE run_plans SET starts_on = starts_on - 1")
    op.execute(
        """
        UPDATE run_plans p
        SET weeks = p.weeks + 1
        WHERE p.weeks < 104
          AND EXISTS (
            SELECT 1 FROM run_plan_items i
            WHERE i.plan_id = p.id AND i.week = p.weeks AND i.deleted_at IS NULL
          )
          AND NOT EXISTS (
            SELECT 1 FROM run_plans q
            WHERE q.user_id = p.user_id AND q.id <> p.id AND q.deleted_at IS NULL
              AND q.starts_on = p.starts_on + 7 * p.weeks
          )
        """
    )
    op.create_check_constraint(
        op.f("ck_run_plans_starts_on_sunday"), "run_plans", "extract(isodow FROM starts_on) = 7"
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_constraint(op.f("ck_run_plans_starts_on_sunday"), "run_plans", type_="check")
    # A run on a plan's first Sunday falls before a Monday start: it goes.
    op.execute(
        """
        UPDATE run_plan_items
        SET deleted_at = coalesce(deleted_at, now()), week = 0, weekday = 0
        WHERE week = 0 AND weekday = 0
        """
    )
    op.execute(
        """
        UPDATE run_plan_items
        SET week = (7 * week + weekday - 1) / 7,
            weekday = (7 * week + weekday - 1) % 7
        WHERE NOT (week = 0 AND weekday = 0)
        """
    )
    op.execute("UPDATE run_plans SET starts_on = starts_on + 1")
    op.create_check_constraint(
        op.f("ck_run_plans_starts_on_monday"), "run_plans", "extract(isodow FROM starts_on) = 1"
    )
