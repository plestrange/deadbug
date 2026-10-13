from alembic.autogenerate import compare_metadata
from alembic.migration import MigrationContext
from sqlalchemy import Engine

from deadbug_api.models import Base


def test_models_match_migrations(engine: Engine) -> None:
    """Fails if a model changed without a migration (or the other way round)."""
    with engine.connect() as conn:
        diff = compare_metadata(MigrationContext.configure(conn), Base.metadata)
    assert diff == []
