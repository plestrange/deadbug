from sqlalchemy import update
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Exercise
from deadbug_api.names import exercise_name_key
from deadbug_api.tidy_names import tidy_all
from tests.factories import builtin_exercise, custom_exercise, user


def saved_as(db: DbSession, exercise: Exercise, name: str) -> Exercise:
    """An exercise saved before names were tidied, as typed."""
    db.execute(
        update(Exercise)
        .where(Exercise.id == exercise.id)
        .values(name=name, name_key=exercise_name_key(name))
    )
    db.expire(exercise)
    return exercise


def test_renames_library_and_custom_exercises(db: DbSession) -> None:
    me = user(db)
    library = saved_as(db, builtin_exercise(db), "Dead Bugs")
    mine = saved_as(db, custom_exercise(db, me), "bird dog")
    tidy = custom_exercise(db, me, "Clamshell")

    result = tidy_all(db)

    assert [(old, e.name) for old, e in result.renamed] == [
        ("Dead Bugs", "Dead bug"),
        ("bird dog", "Bird dog"),
    ]
    assert result.clashes == []
    assert (library.name, mine.name, tidy.name) == ("Dead bug", "Bird dog", "Clamshell")
    assert library.name_key == "deadbug"
    assert tidy_all(db).renamed == []  # nothing left to do


def test_keeps_a_custom_name_that_would_clash(db: DbSession) -> None:
    me = user(db)
    custom_exercise(db, me, "Dumbbell fly")
    # Its key is "dumbbellflye", so it was allowed; tidied it would be "Dumbbell fly".
    flyes = saved_as(db, custom_exercise(db, me, "Chest stretch"), "Dumbbell Flyes")

    result = tidy_all(db)

    assert result.renamed == []
    assert result.clashes == [(flyes, "Dumbbell fly")]
    assert flyes.name == "Dumbbell Flyes"
