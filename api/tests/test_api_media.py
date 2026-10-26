"""Exercise images: which wger images are offered, and copying one in with its credit."""

from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from deadbug_api import deps, media
from deadbug_api.main import app
from tests.factories import builtin_exercise

LICENSES = [
    {"id": 1, "short_name": "CC-BY-SA 3", "url": "https://cc/by-sa/3"},
    {"id": 2, "short_name": "CC-BY-SA 4", "url": "https://cc/by-sa/4"},
    {"id": 5, "short_name": "ODbL", "url": "https://odbl"},
]


def image(ref: str, exercise: int, **changes: Any) -> dict[str, Any]:
    return {
        "uuid": ref,
        "exercise": exercise,
        "image": f"https://wger.de/media/{ref}.png",
        "thumbnails": {"medium": f"https://wger.de/media/{ref}.png.400x400.png"},
        "license": 2,
        "license_author": "Everkinetic",
        "license_author_url": "https://everkinetic.com",
        "license_derivative_source_url": "",
        "is_ai_generated": False,
    } | changes


IMAGES = [
    image("good", 10),
    image("good-2", 10, license=1, license_author="Someone"),
    image("no-author", 10, license_author=" "),
    image("ai", 10, is_ai_generated=True),
    image("odbl", 10, license=5),
    image("adapted", 11, license_derivative_source_url="https://original"),
]
NAMES = [
    {"exercise": "10", "name": "Bird Dog"},
    {"exercise": "11", "name": "Bird dog with band"},
]


class FakeWger(media.Wger):
    def __init__(self) -> None:
        self.images = list(IMAGES)
        super().__init__(fetch_json=self._fetch)

    def _fetch(self, url: str) -> Any:
        if "/license/" in url:
            return {"results": LICENSES}
        if "/exercise-translation/" in url:
            return {"results": NAMES}
        return {"results": self.images}

    def download(self, candidate: media.Candidate) -> tuple[bytes, str]:
        return b"png-bytes-" + candidate.ref.encode(), "image/png"


@pytest.fixture
def wger(tmp_path: Path) -> FakeWger:
    fake = FakeWger()
    app.dependency_overrides[deps.wger] = lambda: fake
    app.dependency_overrides[deps.media_store] = lambda: media.LocalMediaStore(tmp_path)
    return fake


@pytest.fixture
def bird_dog(db: DbSession) -> str:
    exercise = builtin_exercise(db, "Bird dog", ref="Bird_Dog")
    db.flush()
    return str(exercise.id)


def test_only_usable_images_are_offered(client: TestClient, wger: FakeWger, bird_dog: str) -> None:
    found = client.get(f"/exercises/{bird_dog}/image-search").json()
    assert [(c["ref"], c["exercise_name"]) for c in found] == [
        ("good", "Bird Dog"),  # its own name first
        ("good-2", "Bird Dog"),
        ("adapted", "Bird dog with band"),
    ]
    good, _, adapted = found
    assert (good["credit"], good["license_url"], good["source_url"]) == (
        "Everkinetic · CC-BY-SA 4 · wger",
        "https://cc/by-sa/4",
        "https://wger.de/en/exercise/10/view-base",
    )
    assert adapted["credit"] == "Everkinetic (adapted) · CC-BY-SA 4 · wger"
    assert adapted["derivative_source_url"] == "https://original"

    other = client.get(f"/exercises/{bird_dog}/image-search", params={"q": "with band"}).json()
    assert [c["ref"] for c in other] == ["adapted"]


def test_adding_copies_the_image_with_its_credit(
    client: TestClient, wger: FakeWger, bird_dog: str, tmp_path: Path
) -> None:
    added = client.post(f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": "good"})
    assert added.status_code == 201
    body = added.json()
    assert (body["author"], body["license"], body["mine"]) == ("Everkinetic", "CC-BY-SA 4", True)
    path = f"exercises/{bird_dog}/wger-good.png"
    assert body["url"] == f"http://testserver/media/{path}"
    assert (tmp_path / path).read_bytes() == b"png-bytes-good"

    again = client.post(f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": "good"})
    assert again.json()["id"] == body["id"]  # already there
    detail = client.get(f"/exercises/{bird_dog}").json()
    assert [m["id"] for m in detail["media"]] == [body["id"]]


def test_an_image_that_is_no_longer_usable_is_refused(
    client: TestClient, wger: FakeWger, bird_dog: str
) -> None:
    client.get(f"/exercises/{bird_dog}/image-search")  # loads the catalog
    wger.images = [image("good", 10, license_author="")]  # wger lost the author since
    refused = client.post(f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": "good"})
    assert refused.status_code == 422
    for ref in ("ai", "no-author", "odbl", "missing"):
        r = client.post(f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": ref})
        assert r.status_code == 422, ref


def test_removing_an_image_you_added(
    client: TestClient, wger: FakeWger, bird_dog: str, tmp_path: Path
) -> None:
    added = client.post(
        f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": "good"}
    ).json()
    assert client.delete(f"/exercises/{bird_dog}/media/{added['id']}").status_code == 204
    assert client.get(f"/exercises/{bird_dog}").json()["media"] == []
    assert not (tmp_path / f"exercises/{bird_dog}/wger-good.png").exists()
    # It can be added again afterwards.
    again = client.post(f"/exercises/{bird_dog}/media", json={"source": "wger", "ref": "good"})
    assert again.status_code == 201


def test_wger_unreachable_is_a_bad_gateway(client: TestClient, wger: FakeWger, bird_dog: str):
    def offline(url: str) -> Any:
        raise media.SourceError("Can't reach wger.de")

    wger._fetch_json = offline
    r = client.get(f"/exercises/{bird_dog}/image-search")
    assert (r.status_code, r.json()["detail"]) == (502, "Can't reach wger.de")
