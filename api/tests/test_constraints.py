"""Database rules decided on 2026-10-12 (see docs/data-model.md, "Constraints")."""

from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import (
    BlockExercise,
    Exercise,
    ExerciseNote,
    Loop,
    Session,
    SetLog,
    Workout,
    WorkoutBlock,
)
from deadbug_api.models.enums import ExerciseSource, SessionStatus, Side, Sides
from tests.factories import (
    NOW,
    add,
    assert_rejected,
    block,
    block_exercise,
    builtin_exercise,
    custom_exercise,
    session,
    session_block,
    session_exercise,
    user,
    workout,
)

# Unique rules ignore deleted rows


def test_second_live_note_on_an_exercise_is_rejected(db: DbSession) -> None:
    me, ex = user(db), builtin_exercise(db)
    add(db, ExerciseNote(user_id=me.id, exercise_id=ex.id, note="Keep hips stacked"))
    assert_rejected(
        db,
        "uq_exercise_notes_user_id_exercise_id",
        ExerciseNote(user_id=me.id, exercise_id=ex.id, note="Again"),
    )


def test_deleted_note_does_not_block_a_new_one(db: DbSession) -> None:
    me, ex = user(db), builtin_exercise(db)
    add(db, ExerciseNote(user_id=me.id, exercise_id=ex.id, note="Old", deleted_at=NOW))
    add(db, ExerciseNote(user_id=me.id, exercise_id=ex.id, note="New"))


# Positions: unique in plans, free in sessions


def test_two_blocks_in_one_position_of_a_workout_are_rejected(db: DbSession) -> None:
    me = user(db)
    w, b1, b2 = workout(db, me), block(db, me), block(db, me, name="Strength")
    add(db, WorkoutBlock(workout_id=w.id, block_id=b1.id, position=0))
    assert_rejected(
        db,
        "uq_workout_blocks_workout_id_position",
        WorkoutBlock(workout_id=w.id, block_id=b2.id, position=0),
    )


def test_two_exercises_in_one_position_of_a_block_are_rejected(db: DbSession) -> None:
    me = user(db)
    blk, ex = block(db, me), builtin_exercise(db)
    block_exercise(db, blk, ex, position=0)
    assert_rejected(
        db,
        "uq_block_exercises_block_id_position",
        BlockExercise(block_id=blk.id, exercise_id=ex.id, position=0),
    )


def test_session_exercises_may_share_a_position_while_reordering(db: DbSession) -> None:
    me = user(db)
    sblock, ex = session_block(db, session(db, me)), builtin_exercise(db)
    session_exercise(db, sblock, ex, position=0)
    session_exercise(db, sblock, ex, position=0)


# Versions form a straight line


def test_is_current_follows_superseded_by(db: DbSession) -> None:
    me = user(db)
    v2 = workout(db, me)
    v1 = workout(db, me, superseded_by=v2.id)
    db.refresh(v1)
    db.refresh(v2)
    assert (v1.is_current, v2.is_current) == (False, True)


def test_two_versions_cannot_share_a_next_version(db: DbSession) -> None:
    me = user(db)
    v2 = workout(db, me)
    workout(db, me, superseded_by=v2.id)
    assert_rejected(
        db,
        "uq_workouts_superseded_by",
        Workout(user_id=me.id, name="PT routine", superseded_by=v2.id),
    )


def test_a_version_cannot_supersede_itself(db: DbSession) -> None:
    w = workout(db, user(db))
    w.superseded_by = w.id
    assert_rejected(db, "ck_workouts_not_superseded_by_self", w)


def test_a_block_version_cannot_supersede_itself(db: DbSession) -> None:
    b = block(db, user(db))
    b.superseded_by = b.id
    assert_rejected(db, "ck_blocks_not_superseded_by_self", b)


# Exercise names


def test_custom_names_clash_ignoring_case_punctuation_and_plurals(db: DbSession) -> None:
    me = user(db)
    custom_exercise(db, me, "Bird dog")
    for name in ("bird-dog", "Birddogs", "BIRD DOGS"):
        assert_rejected(
            db,
            "uq_exercises_user_id_name_key",
            Exercise(user_id=me.id, name=name, source=ExerciseSource.custom),
        )


def test_custom_names_are_unique_per_user_only(db: DbSession) -> None:
    custom_exercise(db, user(db, "user-1"), "Bird dog")
    custom_exercise(db, user(db, "user-2"), "Bird dog")


def test_custom_exercise_may_share_a_builtin_name(db: DbSession) -> None:
    builtin_exercise(db, "Dead bug")
    custom_exercise(db, user(db), "Dead bug")


def test_deleted_custom_exercise_frees_its_name(db: DbSession) -> None:
    me = user(db)
    custom_exercise(db, me, "Bird dog", deleted_at=NOW)
    custom_exercise(db, me, "Bird dog")


def test_name_without_letters_or_digits_is_rejected(db: DbSession) -> None:
    me = user(db)
    assert_rejected(
        db,
        "ck_exercises_name_key_not_empty",
        Exercise(user_id=me.id, name="---", source=ExerciseSource.custom),
    )


def test_builtin_exercise_is_imported_once(db: DbSession) -> None:
    builtin_exercise(db, "Dead bug", ref="Dead_Bug")
    assert_rejected(
        db,
        "uq_exercises_source_source_ref",
        Exercise(name="Dead bug 2", source=ExerciseSource.free_exercise_db, source_ref="Dead_Bug"),
    )


def test_builtin_exercise_cannot_have_an_owner(db: DbSession) -> None:
    me = user(db)
    assert_rejected(
        db,
        "ck_exercises_custom_iff_owned",
        Exercise(user_id=me.id, name="X", source=ExerciseSource.free_exercise_db, source_ref="X"),
    )


def test_custom_exercise_must_have_an_owner(db: DbSession) -> None:
    assert_rejected(
        db, "ck_exercises_custom_iff_owned", Exercise(name="Mine", source=ExerciseSource.custom)
    )


# Set logs: one per exercise, round and side


def test_round_cannot_be_logged_twice(db: DbSession) -> None:
    me = user(db)
    sx = session_exercise(db, session_block(db, session(db, me)), builtin_exercise(db))
    add(db, SetLog(session_exercise_id=sx.id, round=1, reps=10))
    assert_rejected(
        db,
        "uq_set_logs_session_exercise_id_round_side",
        SetLog(session_exercise_id=sx.id, round=1, reps=10),
    )


def test_each_side_logs_left_and_right_once(db: DbSession) -> None:
    me = user(db)
    sx = session_exercise(
        db, session_block(db, session(db, me)), builtin_exercise(db), sides=Sides.each_side
    )
    add(db, SetLog(session_exercise_id=sx.id, round=1, side=Side.left, duration_s=30))
    add(db, SetLog(session_exercise_id=sx.id, round=1, side=Side.right, duration_s=30))
    assert_rejected(
        db,
        "uq_set_logs_session_exercise_id_round_side",
        SetLog(session_exercise_id=sx.id, round=1, side=Side.left, duration_s=30),
    )


# Sessions: one running, any number paused


def test_only_one_session_in_progress(db: DbSession) -> None:
    me = user(db)
    session(db, me)
    assert_rejected(
        db,
        "uq_sessions_user_id_in_progress",
        Session(user_id=me.id, name="Run", status=SessionStatus.in_progress),
    )


def test_paused_sessions_do_not_block_a_new_one(db: DbSession) -> None:
    me = user(db)
    session(db, me, status=SessionStatus.paused)
    session(db, me, status=SessionStatus.paused)
    session(db, me)


def test_session_can_point_at_where_to_resume(db: DbSession) -> None:
    me = user(db)
    sess = session(db, me)
    sx = session_exercise(db, session_block(db, sess), builtin_exercise(db))
    sess.resume_session_exercise_id = sx.id
    sess.resume_round = 2
    db.flush()


# Loops


def test_two_live_loops_with_one_name_are_rejected(db: DbSession) -> None:
    me, points = user(db), [[0, 0], [0, 0.01]]
    add(db, Loop(user_id=me.id, name="Park loop", distance_m=4440, points=points, deleted_at=NOW))
    add(db, Loop(user_id=me.id, name="Park loop", distance_m=4440, points=points))
    assert_rejected(
        db,
        "uq_loops_user_id_name",
        Loop(user_id=me.id, name="PARK loop", distance_m=5000, points=points),
    )


def test_a_loop_without_a_distance_is_rejected(db: DbSession) -> None:
    me = user(db)
    assert_rejected(
        db,
        "ck_loops_distance_positive",
        Loop(user_id=me.id, name="Park loop", distance_m=0, points=[[0, 0], [0, 0.01]]),
    )
