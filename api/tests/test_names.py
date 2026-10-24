import json
from pathlib import Path

import pytest

from deadbug_api.names import exercise_name_key, tidy_exercise_name

CASES = json.loads(
    (Path(__file__).parents[2] / "shared" / "exercise-name-key-cases.json").read_text()
)["cases"]


@pytest.mark.parametrize("case", CASES, ids=[c["name"] or "<empty>" for c in CASES])
def test_exercise_name_key(case: dict[str, str]) -> None:
    assert exercise_name_key(case["name"]) == case["key"]


@pytest.mark.parametrize(
    ("name", "tidy"),
    [
        # Sentence case, keeping proper names and acronyms
        ("bird dog", "Bird dog"),
        ("DEAD BUG", "Dead bug"),
        ("Close-Grip EZ-Bar Curl with Band", "Close-grip EZ-bar curl with band"),
        ("Kettlebell Turkish Get-Up (Lunge style)", "Kettlebell Turkish get-up (lunge style)"),
        ("Conan's Wheel", "Conan's wheel"),
        ("Farmer's Walk", "Farmer's walk"),
        ("T-Bar Row", "T-bar row"),
        # The movement in the singular
        ("Bird Dogs", "Bird dog"),
        ("Clamshells", "Clamshell"),
        ("Dumbbell Flyes", "Dumbbell fly"),
        ("Box Squats with Bands", "Box squat with bands"),
        ("Hug Knees To Chest", "Hug knees to chest"),
        ("Rocky Pull-Ups/Pulldowns", "Rocky pull-up/pulldown"),
        ("Battling Ropes", "Battling ropes"),
        ("Good Mornings", "Good mornings"),
        ("Triceps Pushdown", "Triceps pushdown"),
        ("Bench Press", "Bench press"),
        ("Hip 90s", "Hip 90s"),
        # Standard hyphens
        ("Pushups", "Push-up"),
        ("Barbell Step Ups", "Barbell step-up"),
        ("Single Arm Row", "Single-arm row"),
        ("Reverse Grip Bent-Over Rows", "Reverse-grip bent-over row"),
        # Variants in parentheses
        ("Barbell Bench Press - Medium Grip", "Barbell bench press (medium grip)"),
        ("Dumbbell Tricep Extension -Pronated Grip", "Dumbbell tricep extension (pronated grip)"),
        ("Calves-SMR", "Calves (SMR)"),
        ("Anterior Tibialis-SMR", "Anterior tibialis (SMR)"),
        # Spacing and leftovers
        ("  Dead   bug  ", "Dead bug"),
        ("- Plank", "Plank"),
        ("---", "---"),
        ("", ""),
    ],
)
def test_tidy_exercise_name(name: str, tidy: str) -> None:
    assert tidy_exercise_name(name) == tidy


def test_tidying_keeps_the_library_names_apart() -> None:
    raw = json.loads(
        (Path(__file__).parents[1] / "src/deadbug_api/seed/data/free-exercise-db.json").read_text()
    )
    tidied = [tidy_exercise_name(e["name"]) for e in raw]
    assert len(set(tidied)) == len(tidied)
    # Tidy names stay as they are, so a re-import changes nothing.
    assert [tidy_exercise_name(name) for name in tidied] == tidied
