"""Test database setup.

Database tests run against real Postgres: a separate deadbug_test database in the local
container, recreated and migrated once per test run. Each test runs inside a transaction
that is rolled back afterwards, so tests don't affect each other.
"""

from collections.abc import Iterator
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import Engine, create_engine, text
from sqlalchemy.engine import make_url
from sqlalchemy.orm import Session

from deadbug_api.config import settings
from deadbug_api.deps import get_db
from deadbug_api.main import app

API_DIR = Path(__file__).parents[1]
TEST_DB_URL = make_url(settings.database_url).set(database="deadbug_test")


def _alembic_config() -> Config:
    config = Config(str(API_DIR / "alembic.ini"))
    config.attributes["database_url"] = TEST_DB_URL.render_as_string(hide_password=False)
    return config


@pytest.fixture(scope="session")
def engine() -> Iterator[Engine]:
    admin = create_engine(TEST_DB_URL.set(database="postgres"), isolation_level="AUTOCOMMIT")
    try:
        with admin.connect() as conn:
            conn.execute(text("DROP DATABASE IF EXISTS deadbug_test WITH (FORCE)"))
            conn.execute(text("CREATE DATABASE deadbug_test"))
    except Exception as exc:
        pytest.exit(f"Can't reach Postgres. Is it running? (docker compose up -d)\n{exc}", 1)
    finally:
        admin.dispose()

    # Migrate down and up again first, so every run also proves the downgrade works.
    config = _alembic_config()
    command.upgrade(config, "head")
    command.downgrade(config, "base")
    command.upgrade(config, "head")

    test_engine = create_engine(TEST_DB_URL)
    yield test_engine
    test_engine.dispose()


@pytest.fixture
def db(engine: Engine) -> Iterator[Session]:
    """A session whose work is rolled back after the test.

    Commits inside the test become savepoints, so code under test can commit normally.
    """
    with engine.connect() as conn:
        outer = conn.begin()
        session = Session(bind=conn, join_transaction_mode="create_savepoint")
        try:
            yield session
        finally:
            session.close()
            outer.rollback()


@pytest.fixture
def client(db: Session, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    """An API client signed in as the dev user, using the rolled-back test session."""
    monkeypatch.setattr(settings, "dev_api_key", "test-key")
    app.dependency_overrides[get_db] = lambda: db
    try:
        yield TestClient(app, headers={"X-API-Key": "test-key"})
    finally:
        app.dependency_overrides.clear()
