"""app errors

The phone's error log, uploaded on its own so it can be read without the phone.

Revision ID: 7d2e5b9c1a43
Revises: c4f81b2e6a97
Create Date: 2026-12-09 21:00:00

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "7d2e5b9c1a43"
down_revision: str | Sequence[str] | None = "c4f81b2e6a97"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "app_errors",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("client_id", sa.Text(), nullable=False),
        sa.Column("occurred_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("kind", sa.Text(), nullable=False),
        sa.Column("message", sa.Text(), nullable=False),
        sa.Column("route", sa.Text(), nullable=True),
        sa.Column("stack", sa.Text(), nullable=True),
        sa.Column("count", sa.Integer(), server_default="1", nullable=False),
        sa.Column("app_build", sa.Text(), nullable=True),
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
            "kind IN ('flutter', 'async', 'opened')", name=op.f("ck_app_errors_kind_known")
        ),
        sa.CheckConstraint("count >= 1", name=op.f("ck_app_errors_count_positive")),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_app_errors_user_id_users")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_app_errors")),
    )
    op.create_index(
        "uq_app_errors_user_id_client_id", "app_errors", ["user_id", "client_id"], unique=True
    )
    op.create_index(
        "ix_app_errors_user_id_occurred_at",
        "app_errors",
        ["user_id", sa.literal_column("occurred_at DESC")],
        unique=False,
    )


def downgrade() -> None:
    op.drop_table("app_errors")
