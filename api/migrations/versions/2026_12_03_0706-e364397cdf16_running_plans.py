"""running plans

Running plans (run_plans with their run_plan_items, versioned by date like the
template), and schedule_items.run_item_id for runs copied onto days changed by hand.

Revision ID: e364397cdf16
Revises: b23cfdafa44f
Create Date: 2026-12-03 07:06:20.594160

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "e364397cdf16"
down_revision: str | Sequence[str] | None = "b23cfdafa44f"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "run_plans",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("starts_on", sa.Date(), nullable=False),
        sa.Column("weeks", sa.Integer(), nullable=False),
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
        sa.CheckConstraint(
            "extract(isodow FROM starts_on) = 1", name=op.f("ck_run_plans_starts_on_monday")
        ),
        sa.CheckConstraint("weeks BETWEEN 1 AND 104", name=op.f("ck_run_plans_weeks_in_range")),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], name=op.f("fk_run_plans_user_id_users")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_run_plans")),
    )
    op.create_index("ix_run_plans_user_id", "run_plans", ["user_id"], unique=False)
    op.create_table(
        "run_plan_items",
        sa.Column("plan_id", sa.UUID(), nullable=False),
        sa.Column("week", sa.Integer(), nullable=False),
        sa.Column("weekday", sa.Integer(), nullable=False),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.Column("kind", sa.Text(), nullable=False),
        sa.Column("target_distance_m", sa.Double(), nullable=True),
        sa.Column("target_duration_s", sa.Integer(), nullable=True),
        sa.Column("active_from", sa.Date(), nullable=False),
        sa.Column("active_until", sa.Date(), nullable=True),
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
        sa.CheckConstraint(
            "kind IN ('running', 'cycling')", name=op.f("ck_run_plan_items_kind_cardio")
        ),
        sa.CheckConstraint(
            "(target_distance_m IS NULL OR target_distance_m > 0) AND (target_duration_s IS NULL OR target_duration_s > 0)",
            name=op.f("ck_run_plan_items_targets_positive"),
        ),
        sa.CheckConstraint(
            "active_until IS NULL OR active_until > active_from",
            name=op.f("ck_run_plan_items_ends_after_start"),
        ),
        sa.CheckConstraint("week >= 0", name=op.f("ck_run_plan_items_week_positive")),
        sa.CheckConstraint(
            "weekday BETWEEN 0 AND 6", name=op.f("ck_run_plan_items_weekday_in_week")
        ),
        sa.ForeignKeyConstraint(
            ["plan_id"], ["run_plans.id"], name=op.f("fk_run_plan_items_plan_id_run_plans")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_run_plan_items")),
    )
    op.create_index(op.f("ix_run_plan_items_plan_id"), "run_plan_items", ["plan_id"], unique=False)
    op.add_column("schedule_items", sa.Column("run_item_id", sa.UUID(), nullable=True))
    op.create_foreign_key(
        op.f("fk_schedule_items_run_item_id_run_plan_items"),
        "schedule_items",
        "run_plan_items",
        ["run_item_id"],
        ["id"],
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_constraint(
        op.f("fk_schedule_items_run_item_id_run_plan_items"), "schedule_items", type_="foreignkey"
    )
    op.drop_column("schedule_items", "run_item_id")
    op.drop_index(op.f("ix_run_plan_items_plan_id"), table_name="run_plan_items")
    op.drop_table("run_plan_items")
    op.drop_index("ix_run_plans_user_id", table_name="run_plans")
    op.drop_table("run_plans")
