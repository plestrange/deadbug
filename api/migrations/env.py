from logging.config import fileConfig

from alembic import context
from sqlalchemy import create_engine, pool

from deadbug_api.config import settings
from deadbug_api.models import Base

config = context.config

if config.config_file_name is not None:
    # Leaving loggers already set up alone (the tests run migrations in-process).
    fileConfig(config.config_file_name, disable_existing_loggers=False)

target_metadata = Base.metadata

# Tests point migrations at the test database by setting this attribute.
database_url = config.attributes.get("database_url", settings.database_url)


def run_migrations_offline() -> None:
    """Write the migration SQL to stdout instead of running it (alembic upgrade --sql)."""
    context.configure(
        url=database_url,
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
    )
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online() -> None:
    engine = create_engine(database_url, poolclass=pool.NullPool)
    with engine.connect() as connection:
        context.configure(connection=connection, target_metadata=target_metadata)
        with context.begin_transaction():
            context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
