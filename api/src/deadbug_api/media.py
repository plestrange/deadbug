"""Exercise images from other sources, copied into our own media store with their credit.

Only images we may use and can credit come in: a license we allow, a named author, and
not AI-generated (who can license those is unsettled). Anything else is left out, and the
exercise keeps no image until another source has one.

wger (wger.de) is the first source. Its images and English exercise names are fetched
whole, about 1 MB, and kept for an hour; searching happens here, with our own name
matching.
"""

import json
import mimetypes
import time
import urllib.request
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Protocol

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from deadbug_api.models import Exercise, ExerciseMedia
from deadbug_api.models.enums import MediaKind, MediaSource
from deadbug_api.names import exercise_name_key

WGER_API = "https://wger.de/api/v2"
ALLOWED_LICENSES = {"CC-BY-SA 3", "CC-BY-SA 4", "CC-BY 4", "CC0"}
IMAGE_TYPES = {"image/png", "image/jpeg", "image/webp", "image/gif"}
MAX_IMAGE_BYTES = 10 * 1024 * 1024
TIMEOUT_S = 20


class SourceError(Exception):
    """The source couldn't be reached, or sent something we can't use."""


def _get(url: str) -> tuple[bytes, str]:
    request = urllib.request.Request(url, headers={"User-Agent": "deadbug-api"})
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_S) as response:
            data = response.read(MAX_IMAGE_BYTES + 1)
            content_type = response.headers.get_content_type()
    except OSError as exc:
        raise SourceError(f"Can't reach {url.split('/')[2]}") from exc
    if len(data) > MAX_IMAGE_BYTES:
        raise SourceError("The image is too large")
    return data, content_type


def _get_json(url: str) -> Any:
    data, _ = _get(url)
    return json.loads(data)


@dataclass(frozen=True)
class Candidate:
    """An image you could use, with everything its credit needs."""

    ref: str
    exercise_name: str
    image_url: str
    thumbnail_url: str
    author: str
    author_url: str | None
    license: str
    license_url: str | None
    source_url: str
    derivative_source_url: str | None

    @property
    def credit(self) -> str:
        adapted = " (adapted)" if self.derivative_source_url else ""
        return f"{self.author}{adapted} · {self.license} · wger"


class Wger:
    """wger's usable images, refreshed hourly. [fetch_json] is swapped out in tests."""

    def __init__(self, fetch_json: Callable[[str], Any] = _get_json, ttl_s: float = 3600):
        self._fetch_json = fetch_json
        self._ttl_s = ttl_s
        self._loaded_at: float | None = None
        self._candidates: list[Candidate] = []
        # Why images were left out at the last load, for the import's report.
        self.left_out: Counter[str] = Counter()

    def _all(self, path: str) -> list[dict[str, Any]]:
        url: str | None = f"{WGER_API}/{path}"
        results: list[dict[str, Any]] = []
        while url:
            page = self._fetch_json(url)
            results += page["results"]
            url = page.get("next")
        return results

    def _load(self) -> list[Candidate]:
        licenses = {
            lic["id"]: (lic["short_name"], lic.get("url"))
            for lic in self._all("license/?limit=100")
        }
        names = {
            int(t["exercise"]): t["name"].strip()
            for t in self._all("exercise-translation/?language=2&limit=1000")
        }
        candidates = []
        self.left_out = Counter()
        for image in self._all("exerciseimage/?limit=1000"):
            license_name, license_url = licenses.get(image["license"], (None, None))
            author = (image.get("license_author") or "").strip()
            name = names.get(image["exercise"])
            reason = (
                "AI-generated"
                if image.get("is_ai_generated", True)
                else "no author"
                if not author
                else f"license {license_name}"
                if license_name not in ALLOWED_LICENSES
                else "no English name"
                if not name
                else None
            )
            if reason:
                self.left_out[reason] += 1
                continue
            thumbnails = image.get("thumbnails") or {}
            candidates.append(
                Candidate(
                    ref=image["uuid"],
                    exercise_name=name,
                    image_url=image["image"],
                    thumbnail_url=thumbnails.get("medium") or image["image"],
                    author=author,
                    author_url=image.get("license_author_url") or None,
                    license=license_name,
                    license_url=license_url,
                    source_url=f"https://wger.de/en/exercise/{image['exercise']}/view-base",
                    derivative_source_url=image.get("license_derivative_source_url") or None,
                )
            )
        return candidates

    def candidates(self, fresh: bool = False) -> list[Candidate]:
        """Every usable image. [fresh] checks wger again, e.g. before copying one."""
        stale = self._loaded_at is None or time.monotonic() - self._loaded_at > self._ttl_s
        if fresh or stale:
            self._candidates = self._load()
            self._loaded_at = time.monotonic()
        return self._candidates

    def search(self, query: str) -> list[Candidate]:
        """Usable images of exercises whose name contains the query, closest names first."""
        key = exercise_name_key(query)
        if not key:
            return []
        found = [c for c in self.candidates() if key in exercise_name_key(c.exercise_name)]
        return sorted(found, key=lambda c: (len(c.exercise_name), c.exercise_name.lower()))

    def find(self, ref: str) -> Candidate | None:
        """The image [ref] if it's still usable, checked with wger now."""
        return next((c for c in self.candidates(fresh=True) if c.ref == ref), None)

    def download(self, candidate: Candidate) -> tuple[bytes, str]:
        data, content_type = _get(candidate.image_url)
        if content_type not in IMAGE_TYPES:
            raise SourceError(f"Not an image we can show ({content_type})")
        return data, content_type


# Where copies are kept


class MediaStore(Protocol):
    def put(self, path: str, data: bytes, content_type: str) -> None: ...

    def delete(self, path: str) -> None: ...

    def url(self, path: str, base_url: str) -> str:
        """A link to [path]; [base_url] is the API's own address, for local files."""
        ...


class LocalMediaStore:
    """Files in a folder, served by the API at /media. For development."""

    def __init__(self, folder: Path):
        self.folder = folder

    def put(self, path: str, data: bytes, content_type: str) -> None:
        target = self.folder / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    def delete(self, path: str) -> None:
        (self.folder / path).unlink(missing_ok=True)

    def url(self, path: str, base_url: str) -> str:
        return f"{base_url.rstrip('/')}/media/{path}"


class GcsMediaStore:
    """A public Cloud Storage bucket (see infra/media.tf)."""

    def __init__(self, bucket: str):
        from google.cloud import storage  # only needed when deployed

        self.bucket_name = bucket
        self._bucket = storage.Client().bucket(bucket)

    def put(self, path: str, data: bytes, content_type: str) -> None:
        blob = self._bucket.blob(path)
        blob.cache_control = "public, max-age=31536000, immutable"  # a path never changes
        blob.upload_from_string(data, content_type=content_type)

    def delete(self, path: str) -> None:
        from google.api_core.exceptions import NotFound

        try:
            self._bucket.blob(path).delete()
        except NotFound:
            pass

    def url(self, path: str, base_url: str) -> str:
        return f"https://storage.googleapis.com/{self.bucket_name}/{path}"


def media_path(exercise_id: object, source: str, ref: str, content_type: str) -> str:
    extension = mimetypes.guess_extension(content_type) or ""
    return f"exercises/{exercise_id}/{source}-{ref}{extension}"


# Copying into the library


def attach(
    db: Session,
    store: MediaStore,
    source: Wger,
    exercise: Exercise,
    candidate: Candidate,
    user_id: str | None,
) -> ExerciseMedia:
    """Copy [candidate] into the store and add it to [exercise]; the caller commits.
    An image already on the exercise is returned as it is."""
    existing = db.scalar(
        select(ExerciseMedia).where(
            ExerciseMedia.exercise_id == exercise.id,
            ExerciseMedia.source == MediaSource.wger,
            ExerciseMedia.source_ref == candidate.ref,
            ExerciseMedia.deleted_at.is_(None),
        )
    )
    if existing is not None:
        return existing
    data, content_type = source.download(candidate)
    path = media_path(exercise.id, MediaSource.wger, candidate.ref, content_type)
    store.put(path, data, content_type)
    position = db.scalar(
        select(func.count()).where(
            ExerciseMedia.exercise_id == exercise.id, ExerciseMedia.deleted_at.is_(None)
        )
    )
    media = ExerciseMedia(
        exercise_id=exercise.id,
        user_id=user_id,
        kind=MediaKind.image,
        path=path,
        position=position,
        attribution=candidate.credit,
        source=MediaSource.wger,
        source_ref=candidate.ref,
        source_url=candidate.source_url,
        author=candidate.author,
        author_url=candidate.author_url,
        license=candidate.license,
        license_url=candidate.license_url,
        derivative_source_url=candidate.derivative_source_url,
    )
    db.add(media)
    db.flush()
    return media


def remove(store: MediaStore, media: ExerciseMedia) -> None:
    """Take an image off its exercise, and its copy out of the store; the caller commits."""
    media.deleted_at = func.now()
    store.delete(media.path)
