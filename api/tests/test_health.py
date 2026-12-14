from collections.abc import Iterator

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session

from deadbug_api.deps import get_db
from deadbug_api.main import app

client = TestClient(app)


def test_health(db: Session) -> None:
    app.dependency_overrides[get_db] = lambda: db  # the test database
    try:
        response = client.get("/health")
    finally:
        del app.dependency_overrides[get_db]
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_health_fails_without_the_database() -> None:
    # Nothing listens on port 1, so connecting fails as with a wrong password or an outage.
    broken = create_engine("postgresql+psycopg://nobody@127.0.0.1:1/none")

    def unreachable() -> Iterator[Session]:
        with Session(broken) as db:
            yield db

    app.dependency_overrides[get_db] = unreachable
    try:
        response = client.get("/health")
    finally:
        del app.dependency_overrides[get_db]
    assert response.status_code == 503
    assert response.json() == {"detail": "Database unreachable"}


def test_local_web_app_may_call_the_api() -> None:
    response = client.options(
        "/exercises",
        headers={"Origin": "http://localhost:5000", "Access-Control-Request-Method": "GET"},
    )
    assert response.headers["access-control-allow-origin"] == "http://localhost:5000"


def test_other_websites_may_not() -> None:
    response = client.options(
        "/exercises",
        headers={"Origin": "https://evil.example", "Access-Control-Request-Method": "GET"},
    )
    assert "access-control-allow-origin" not in response.headers
