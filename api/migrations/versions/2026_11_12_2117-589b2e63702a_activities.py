"""activities

Runs and rides recorded on a watch and imported from Health Connect.

Revision ID: 589b2e63702a
Revises: 4fd694dac3e0
Create Date: 2026-11-12 21:17:55.739757

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "589b2e63702a"
down_revision: str | Sequence[str] | None = "4fd694dac3e0"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "activities",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("sport", sa.Text(), nullable=False),
        sa.Column("source_record_id", sa.Text(), nullable=False),
        sa.Column("source_app", sa.Text(), nullable=False),
        sa.Column("external_id", sa.Text(), nullable=True),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ended_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("utc_offset_s", sa.Integer(), nullable=True),
        sa.Column("duration_s", sa.Integer(), nullable=False),
        sa.Column("distance_m", sa.Double(), nullable=True),
        sa.Column("distance_estimated", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("elevation_gain_m", sa.Double(), nullable=True),
        sa.Column("calories_kcal", sa.Integer(), nullable=True),
        sa.Column("heart_rate_avg", sa.Integer(), nullable=True),
        sa.Column("heart_rate_max", sa.Integer(), nullable=True),
        sa.Column("heart_rate", postgresql.JSONB(astext_type=sa.Text()), nullable=True),
        sa.Column("feeling", sa.Text(), nullable=True),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("hidden_at", sa.DateTime(timezone=True), nullable=True),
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
            "feeling IN ('great', 'ok', 'tough', 'pain')", name=op.f("ck_activities_feeling_known")
        ),
        sa.CheckConstraint(
            "sport IN ('running', 'cycling', 'walking', 'other')",
            name=op.f("ck_activities_sport_known"),
        ),
        sa.CheckConstraint(
            "duration_s >= 0 AND (distance_m IS NULL OR distance_m >= 0)",
            name=op.f("ck_activities_measures_not_negative"),
        ),
        sa.CheckConstraint("ended_at >= started_at", name=op.f("ck_activities_ends_after_start")),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_activities_user_id_users")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_activities")),
    )
    op.create_index(
        "ix_activities_user_id_started_at",
        "activities",
        ["user_id", sa.literal_column("started_at DESC")],
        unique=False,
    )
    op.create_index(
        "uq_activities_user_id_source_record_id",
        "activities",
        ["user_id", "source_record_id"],
        unique=True,
    )


def downgrade() -> None:
    op.drop_index("uq_activities_user_id_source_record_id", table_name="activities")
    op.drop_index("ix_activities_user_id_started_at", table_name="activities")
    op.drop_table("activities")
