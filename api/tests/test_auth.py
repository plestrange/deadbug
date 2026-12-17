"""Signing in with Firebase ID tokens, checked against keys made up for the test."""

import http.client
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
from deadbug_api.auth import RETRY_AFTER, FirebaseTokens, InvalidToken, KeysUnavailable
from deadbug_api.config import settings
from deadbug_api.deps import get_db
from deadbug_api.main import app
from deadbug_api.models import User

PROJECT = "test-project"


def make_key(key_id: str = "k1") -> tuple[crypt.RSASigner, str]:
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    private = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    public = key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    return crypt.RSASigner.from_string(private, key_id=key_id), public.decode()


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
        self.down = False

    def __call__(self) -> tuple[dict[str, str], float]:
        self.fetches += 1
        if self.down:
            raise OSError("Google unreachable")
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


def test_old_keys_are_kept_while_google_is_unreachable() -> None:
    keys, now = Keys(), [1000.0]
    tokens = checker(keys, clock=lambda: now[0])
    tokens.verify(token())
    keys.down = True
    now[0] += 3601
    tokens.verify(token())  # the old keys still work
    assert keys.fetches == 2
    tokens.verify(token())  # not tried again straight away
    assert keys.fetches == 2
    now[0] += RETRY_AFTER
    keys.down = False
    tokens.verify(token())
    assert keys.fetches == 3


@pytest.mark.parametrize(
    "failure",
    [OSError("unreachable"), http.client.IncompleteRead(b"{"), ValueError("not JSON")],
)
def test_any_failed_fetch_keeps_the_old_keys(
    failure: Exception, caplog: pytest.LogCaptureFixture
) -> None:
    keys, now = Keys(), [1000.0]
    tokens = checker(keys, clock=lambda: now[0])
    tokens.verify(token())
    now[0] += 3601

    def failing() -> tuple[dict[str, str], float]:
        keys.fetches += 1
        raise failure

    tokens._fetch = failing
    tokens.verify(token())
    tokens.verify(token())  # and waits before trying again
    assert keys.fetches == 2
    assert [r.message for r in caplog.records] == ["Couldn't fetch Google's sign-in keys"]


def test_no_keys_at_all_is_not_a_bad_token() -> None:
    keys, now = Keys(), [1000.0]
    keys.down = True
    tokens = checker(keys, clock=lambda: now[0])
    for _ in range(2):  # and not while waiting to try Google again
        with pytest.raises(KeysUnavailable):
            tokens.verify(token())
    assert keys.fetches == 1


def test_a_key_not_held_while_google_is_unreachable_is_not_a_bad_token() -> None:
    keys, now = Keys(), [1000.0]
    tokens = checker(keys, clock=lambda: now[0])
    tokens.verify(token())
    keys.down = True
    now[0] += 3601
    new_signer, _ = make_key("k2")  # published while Google was unreachable
    with pytest.raises(KeysUnavailable):
        tokens.verify(token(new_signer))
    with pytest.raises(InvalidToken):  # one of the old keys' IDs, badly signed
        tokens.verify(token(OTHER_SIGNER))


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


def test_google_unreachable_with_no_keys_is_a_503(
    db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    keys = Keys()
    keys.down = True
    monkeypatch.setattr(settings, "firebase_project_id", PROJECT)
    monkeypatch.setattr(deps, "firebase_tokens", lambda: checker(keys))
    app.dependency_overrides[get_db] = lambda: db
    try:
        me = TestClient(app).get("/me", headers={"Authorization": f"Bearer {token()}"})
    finally:
        app.dependency_overrides.clear()
    assert (me.status_code, me.json()) == (503, {"detail": "Can't check sign-ins right now"})
