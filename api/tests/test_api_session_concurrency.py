"""Two saves of one session at the same moment, on real connections.

The other tests run inside one rolled-back transaction, so they can't overlap. This one
commits, on its own user, and deletes what it made afterwards.
"""

import threading
import time
import uuid
from collections.abc import Iterator
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Engine, text
from sqlalchemy.orm import Session, sessionmaker

from deadbug_api.config import settings
from deadbug_api.deps import get_db
from deadbug_api.main import app

USER = "concurrency-test-user"


@pytest.fixture
def committing(engine: Engine, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    """An API client whose requests commit, as in production, signed in as [USER]."""

    sessions = sessionmaker(bind=engine, expire_on_commit=False)  # as SessionLocal is

    def real_db() -> Iterator[Session]:
        with sessions() as db:
            yield db

    monkeypatch.setattr(settings, "dev_api_key", "test-key")
    monkeypatch.setattr(settings, "dev_user_id", USER)
    app.dependency_overrides[get_db] = real_db
    try:
        yield TestClient(app, headers={"X-API-Key": "test-key"})
    finally:
        app.dependency_overrides.clear()
        with engine.begin() as conn:
            conn.execute(text("DELETE FROM sessions WHERE user_id = :u"), {"u": USER})
            conn.execute(text("DELETE FROM users WHERE id = :u"), {"u": USER})


def waiting_on_a_lock(engine: Engine) -> bool:
    with engine.connect() as conn:
        return (
            conn.execute(
                text(
                    """
                SELECT count(*) FROM pg_stat_activity
                WHERE datname = current_database() AND wait_event_type = 'Lock'
                """
                )
            ).scalar_one()
            > 0
        )


def body(**kw: Any) -> dict[str, Any]:
    return {
        "name": "PT routine",
        "status": "in_progress",
        "started_at": "2026-12-17T16:00:00Z",
    } | kw


def test_a_save_waits_for_one_in_progress_then_sees_it(
    committing: TestClient, engine: Engine
) -> None:
    session_id = str(uuid.uuid4())
    first = committing.put(f"/sessions/{session_id}", json=body(device_id="phone"))
    assert first.status_code == 200, first.json()
    assert first.json()["revision"] == 1

    # The phone's next save has taken the lock and not yet committed...
    with engine.connect() as phone:
        held = phone.begin()
        phone.execute(text("SELECT id FROM users WHERE id = :u FOR UPDATE"), {"u": USER})

        # ...when the laptop saves the same session, built on revision 1 too.
        answers: list[Any] = []
        laptop = threading.Thread(
            target=lambda: answers.append(
                committing.put(
                    f"/sessions/{session_id}",
                    json=body(name="Laptop", device_id="laptop", base_revision=1),
                )
            )
        )
        laptop.start()
        # Until Postgres shows it waiting on a lock: not just slow to get going.
        deadline = time.monotonic() + 10
        while not waiting_on_a_lock(engine):
            assert laptop.is_alive(), "it didn't wait for the phone's save"
            assert time.monotonic() < deadline, "it never waited on a lock"
            time.sleep(0.05)

        phone.execute(
            text("UPDATE sessions SET name = 'Phone', revision = 2 WHERE id = :id"),
            {"id": session_id},
        )
        held.commit()
        laptop.join(timeout=10)

    [answer] = answers
    assert answer.status_code == 412  # it saw the phone's save, rather than overwriting it
    with engine.connect() as conn:
        assert conn.execute(
            text("SELECT name, revision FROM sessions WHERE id = :id"), {"id": session_id}
        ).one() == ("Phone", 2)
