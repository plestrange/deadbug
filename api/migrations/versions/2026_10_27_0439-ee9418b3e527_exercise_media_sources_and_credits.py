"""exercise media sources and credits

Exercise images are copied into our own media store, so `url` becomes `path` (the API
turns it into a link), and each image keeps where it came from and its full credit. Images
you pick have an owner; imported ones don't.

Nothing wrote to exercise_media before this, so the new required columns need no
defaults. The upgrade stops rather than guess if a row is there after all.

Revision ID: ee9418b3e527
Revises: 4fd694dac3e0
Create Date: 2026-10-27 04:39:59.886910

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "ee9418b3e527"
down_revision: str | Sequence[str] | None = "4fd694dac3e0"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

MEDIA_SOURCE = postgresql.ENUM("wger", name="media_source")
CREDIT_COLUMNS = [
    "source_url",
    "author",
    "author_url",
    "license",
    "license_url",
    "derivative_source_url",
]


def upgrade() -> None:
    op.execute(
        """
        DO $$ BEGIN
          IF EXISTS (SELECT 1 FROM exercise_media) THEN
            RAISE EXCEPTION 'exercise_media has rows; give them a source before migrating';
          END IF;
        END $$
        """
    )
    MEDIA_SOURCE.create(op.get_bind())
    op.alter_column("exercise_media", "url", new_column_name="path")
    op.add_column("exercise_media", sa.Column("user_id", sa.Text(), nullable=True))
    op.add_column(
        "exercise_media",
        sa.Column(
            "source", postgresql.ENUM(name="media_source", create_type=False), nullable=False
        ),
    )
    op.add_column("exercise_media", sa.Column("source_ref", sa.Text(), nullable=False))
    for column in CREDIT_COLUMNS:
        op.add_column("exercise_media", sa.Column(column, sa.Text(), nullable=True))
    op.create_index(op.f("ix_exercise_media_user_id"), "exercise_media", ["user_id"], unique=False)
    op.create_index(
        "uq_exercise_media_exercise_id_source_source_ref",
        "exercise_media",
        ["exercise_id", "source", "source_ref"],
        unique=True,
        postgresql_where=sa.text("deleted_at IS NULL"),
    )
    op.create_foreign_key(
        op.f("fk_exercise_media_user_id_users"), "exercise_media", "users", ["user_id"], ["id"]
    )


def downgrade() -> None:
    op.drop_constraint(
        op.f("fk_exercise_media_user_id_users"), "exercise_media", type_="foreignkey"
    )
    op.drop_index("uq_exercise_media_exercise_id_source_source_ref", table_name="exercise_media")
    op.drop_index(op.f("ix_exercise_media_user_id"), table_name="exercise_media")
    for column in CREDIT_COLUMNS:
        op.drop_column("exercise_media", column)
    op.drop_column("exercise_media", "source_ref")
    op.drop_column("exercise_media", "source")
    op.drop_column("exercise_media", "user_id")
    op.alter_column("exercise_media", "path", new_column_name="url")
    MEDIA_SOURCE.drop(op.get_bind())
