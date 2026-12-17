"""Signing in with Firebase ID tokens, checked against keys made up for the test."""

import time
from collections.abc import Iterator
from typing import Any

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient
from google.auth import crypt, jwt
from sqlalchemy.orm import Session

from deadbug_api import deps
from deadbug_api.auth import FirebaseTokens, InvalidToken
from deadbug_api.config import settings
from deadbug_api.deps import get_db
from deadbug_api.main import app
from deadbug_api.models import User

PROJECT = "test-project"


def make_key() -> tuple[crypt.RSASigner, str]:
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    private = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    public = key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    return crypt.RSASigner.from_string(private, key_id="k1"), public.decode()


SIGNER, PUBLIC = make_key()
OTHER_SIGNER, _ = make_key()


def token(signer: crypt.RSASigner = SIGNER, **changes: Any) -> str:
    now = int(time.time())
    claims = {
        "iss": f"https://securetoken.google.com/{PROJECT}",
        "aud": PROJECT,
        "sub": "firebase-uid-1",
        "iat": now,
        "exp": now + 3600,
        "email": "me@example.com",
        "name": "Me",
    } | changes
    return jwt.encode(signer, {k: v for k, v in claims.items() if v is not None}).decode()


class Keys:
    """Google's key endpoint, counting fetches."""

    def __init__(self) -> None:
        self.fetches = 0

    def __call__(self) -> tuple[dict[str, str], float]:
        self.fetches += 1
        return {"k1": PUBLIC}, 3600.0


def checker(keys: Keys | None = None, clock=time.time) -> FirebaseTokens:
    return FirebaseTokens(PROJECT, fetch=keys or Keys(), clock=clock)


def test_a_valid_token_gives_the_user() -> None:
    claims = checker().verify(token())
    assert (claims["sub"], claims["email"]) == ("firebase-uid-1", "me@example.com")


@pytest.mark.parametrize(
    ("why", "bad"),
    [
        ("expired", token(iat=int(time.time()) - 7200, exp=int(time.time()) - 3600)),
        ("another project's audience", token(aud="other-project")),
        ("another issuer", token(iss="https://securetoken.google.com/other-project")),
        ("no user", token(sub=None)),
        ("signed with another key", token(OTHER_SIGNER)),
        ("not a token", "nonsense"),
    ],
)
def test_bad_tokens_are_refused(why: str, bad: str) -> None:
    with pytest.raises(InvalidToken):
        checker().verify(bad)


def test_keys_are_kept_until_they_expire() -> None:
    keys, now = Keys(), [1000.0]
    tokens = checker(keys, clock=lambda: now[0])
    tokens.verify(token())
    tokens.verify(token())
    assert keys.fetches == 1
    now[0] += 3601
    tokens.verify(token())
    assert keys.fetches == 2


@pytest.fixture
def api(db: Session, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    """An API client with Firebase sign-in on (with the test keys) and the dev key off."""
    monkeypatch.setattr(settings, "firebase_project_id", PROJECT)
    monkeypatch.setattr(settings, "dev_api_key", None)
    monkeypatch.setattr(deps, "firebase_tokens", lambda: checker())
    app.dependency_overrides[get_db] = lambda: db
    try:
        yield TestClient(app)
    finally:
        app.dependency_overrides.clear()


def test_first_sign_in_creates_the_account(
    api: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "signups_open", True)
    me = api.get("/me", headers={"Authorization": f"Bearer {token()}"})
    assert me.status_code == 200
    assert me.json()["id"] == "firebase-uid-1"
    user = db.get_one(User, "firebase-uid-1")
    assert (user.email, user.display_name) == ("me@example.com", "Me")


def test_with_sign_ups_closed_only_existing_accounts_get_in(api: TestClient, db: Session) -> None:
    signed_in = {"Authorization": f"Bearer {token()}"}
    refused = api.get("/me", headers=signed_in)
    assert (refused.status_code, refused.json()) == (403, {"detail": "Sign-ups are closed"})
    assert db.get(User, "firebase-uid-1") is None

    db.add(User(id="firebase-uid-1", email="me@example.com"))
    db.flush()
    assert api.get("/me", headers=signed_in).json()["id"] == "firebase-uid-1"


def test_no_or_bad_sign_in_is_refused(api: TestClient) -> None:
    assert api.get("/me").status_code == 401
    bad = {"Authorization": f"Bearer {token(aud='other-project')}"}
    assert api.get("/me", headers=bad).status_code == 401


def test_the_dev_key_only_works_when_set(api: TestClient, monkeypatch) -> None:
    assert api.get("/me", headers={"X-API-Key": "anything"}).status_code == 401
    monkeypatch.setattr(settings, "dev_api_key", "local-key")
    me = api.get("/me", headers={"X-API-Key": "local-key"})
    assert me.json()["id"] == settings.dev_user_id
