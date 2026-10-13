import json
from pathlib import Path

import pytest

from deadbug_api.names import exercise_name_key

CASES = json.loads(
    (Path(__file__).parents[2] / "shared" / "exercise-name-key-cases.json").read_text()
)["cases"]


@pytest.mark.parametrize("case", CASES, ids=[c["name"] or "<empty>" for c in CASES])
def test_exercise_name_key(case: dict[str, str]) -> None:
    assert exercise_name_key(case["name"]) == case["key"]
