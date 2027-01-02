"""The map key: given to signed-in accounts only, and never shown in the settings."""

from collections.abc import Iterator

import pytest
from fastapi.testclient import TestClient
from pydantic import SecretStr
from sqlalchemy.orm import Session

from deadbug_api import deps
from deadbug_api.config import Settings, settings
from deadbug_api.deps import get_db
from deadbug_api.main import app
from deadbug_api.models import User
from tests.test_auth import PROJECT, checker, token


@pytest.fixture
def api(db: Session, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    """An API client as in production: Firebase sign-in on, the dev key off, a map key set."""
    monkeypatch.setattr(settings, "firebase_project_id", PROJECT)
    monkeypatch.setattr(settings, "dev_api_key", None)
    monkeypatch.setattr(settings, "signups_open", False)
    monkeypatch.setattr(settings, "map_key", SecretStr("made-up-key"))
    monkeypatch.setattr(deps, "firebase_tokens", lambda: checker())
    app.dependency_overrides[get_db] = lambda: db
    try:
        yield TestClient(app)
    finally:
        app.dependency_overrides.clear()


def signed_in() -> dict[str, str]:
    return {"Authorization": f"Bearer {token()}"}


def test_an_account_gets_the_key_and_nothing_stores_it(api: TestClient, db: Session) -> None:
    db.add(User(id="firebase-uid-1", email="me@example.com"))
    db.flush()
    got = api.get("/map-key", headers=signed_in())
    assert (got.status_code, got.json()) == (200, {"key": "made-up-key"})
    assert got.headers["cache-control"] == "no-store"


def test_without_signing_in_there_is_no_key(api: TestClient) -> None:
    refused = api.get("/map-key")
    assert refused.status_code == 401
    assert "made-up-key" not in refused.text


def test_signed_in_without_an_account_there_is_no_key(api: TestClient) -> None:
    refused = api.get("/map-key", headers=signed_in())
    assert refused.status_code == 403
    assert "made-up-key" not in refused.text


@pytest.mark.parametrize("value", [None, "", " \n"])
def test_no_key_set(client: TestClient, monkeypatch: pytest.MonkeyPatch, value: str | None) -> None:
    if value is None:
        monkeypatch.delenv("DEADBUG_MAP_KEY", raising=False)
    else:
        monkeypatch.setenv("DEADBUG_MAP_KEY", value)
    read = Settings(_env_file=None)
    monkeypatch.setattr(settings, "map_key", read.map_key)
    got = client.get("/map-key")
    assert (got.status_code, got.json()) == (200, {"key": None})


def test_the_key_is_trimmed_and_hidden(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DEADBUG_MAP_KEY", " made-up-key\n")
    read = Settings(_env_file=None)
    assert read.map_key is not None
    assert read.map_key.get_secret_value() == "made-up-key"
    assert "made-up-key" not in repr(read)
