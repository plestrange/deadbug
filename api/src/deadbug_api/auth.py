"""Checking Firebase sign-in: the ID token the app sends with each request.

A Firebase ID token is a JWT signed by Google. It's valid when the signature checks out
against Google's current public keys, it hasn't expired, and it was issued by and for our
Firebase project. Its subject is the Firebase user ID, which is our users.id.
"""

import base64
import http.client
import json
import logging
import re
import threading
import time
import urllib.request
from collections.abc import Callable
from typing import Any

from google.auth import jwt

# Google's public keys for Firebase ID tokens, by key ID. They rotate; the response says how
# long to keep them.
CERTS_URL = (
    "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com"
)


log = logging.getLogger(__name__)

# After a failed fetch, how long to wait before trying Google again.
RETRY_AFTER = 60.0


class InvalidToken(Exception):
    """The token isn't a valid sign-in for this project."""


class KeysUnavailable(Exception):
    """Google's keys couldn't be fetched, and there are none kept to fall back on."""


def fetch_certs() -> tuple[dict[str, str], float]:
    """Google's current keys, and how many seconds they may be kept."""
    with urllib.request.urlopen(CERTS_URL, timeout=10) as response:
        certs = json.load(response)
        match = re.search(r"max-age=(\d+)", response.headers.get("Cache-Control", ""))
    return certs, float(match.group(1)) if match else 3600.0


class FirebaseTokens:
    """Verifies ID tokens for one Firebase project, keeping Google's keys until they expire."""

    def __init__(
        self,
        project_id: str,
        fetch: Callable[[], tuple[dict[str, str], float]] = fetch_certs,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self.project_id = project_id
        self._fetch = fetch
        self._clock = clock
        self._certs: dict[str, str] = {}
        self._expires = 0.0
        self._refresh_failed = False
        self._lock = threading.Lock()

    def _current_certs(self) -> dict[str, str]:
        """Google's keys, fetched again once they expire. If Google can't be reached, the
        old keys are kept for now: tokens signed with one of them still check out."""
        with self._lock:
            if self._clock() >= self._expires:
                # It can fail by being unreachable, cut off partway or garbled, or
                # not the JSON expected.
                try:
                    self._certs, max_age = self._fetch()
                except (OSError, http.client.HTTPException, ValueError):
                    # In Cloud Run's logs, at most once a minute: a run of these ends in
                    # 503s once Google stops signing with the keys held.
                    log.warning("Couldn't fetch Google's sign-in keys", exc_info=True)
                    self._expires = self._clock() + RETRY_AFTER
                    self._refresh_failed = True
                else:
                    self._expires = self._clock() + max_age
                    self._refresh_failed = False
            if not self._certs:
                raise KeysUnavailable("Couldn't fetch Google's keys")
            return self._certs

    def verify(self, token: str) -> dict[str, Any]:
        """The token's claims, if it's a valid sign-in for this project."""
        certs = self._current_certs()
        if self._refresh_failed and _key_id(token) not in certs:
            # Maybe signed with a key Google published while we couldn't reach it.
            raise KeysUnavailable("Token signed with a key not yet fetched")
        try:
            claims = jwt.decode(
                token,
                certs=certs,
                audience=self.project_id,
                clock_skew_in_seconds=10,
            )
        except (ValueError, KeyError) as exc:  # bad signature, expired, wrong audience…
            raise InvalidToken(str(exc)) from exc
        if claims.get("iss") != f"https://securetoken.google.com/{self.project_id}":
            raise InvalidToken("Issued for another project")
        if not claims.get("sub"):
            raise InvalidToken("No user ID")
        return claims


def _key_id(token: str) -> str | None:
    """The ID of the key a token says it's signed with, unchecked."""
    try:
        header = token.split(".", 1)[0]
        kid = json.loads(base64.urlsafe_b64decode(header + "=" * (-len(header) % 4)))["kid"]
    except (ValueError, KeyError, TypeError):
        return None
    return kid if isinstance(kid, str) else None
