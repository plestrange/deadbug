"""Migrations that change rows, run on sample rows.

Each test gets its own empty database, migrates to just before the migration, adds rows
as they were then, migrates and checks them. The tests' shared database can't do this: it
is already at the latest version.
"""

import uuid
from collections.abc import Iterator
from typing import Any

import pytest
from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

from tests.conftest import TEST_DB_URL, _alembic_config

URL = TEST_DB_URL.set(database="deadbug_migration_test")


class Migrating:
    def __init__(self) -> None:
        self.config: Config = _alembic_config()
        self.config.attributes["database_url"] = URL.render_as_string(hide_password=False)
        self.engine = create_engine(URL)

    def to(self, revision: str, *, down: bool = False) -> None:
        (command.downgrade if down else command.upgrade)(self.config, revision)

    def run(self, sql: str, **params: Any) -> None:
        with self.engine.begin() as conn:
            conn.execute(text(sql), params)

    def rows(self, sql: str, **params: Any) -> list[tuple[Any, ...]]:
        with self.engine.connect() as conn:
            return [tuple(row) for row in conn.execute(text(sql), params)]


@pytest.fixture
def db() -> Iterator[Migrating]:
    admin = create_engine(TEST_DB_URL.set(database="postgres"), isolation_level="AUTOCOMMIT")
    with admin.connect() as conn:
        conn.execute(text("DROP DATABASE IF EXISTS deadbug_migration_test WITH (FORCE)"))
        conn.execute(text("CREATE DATABASE deadbug_migration_test"))
    migrating = Migrating()
    try:
        yield migrating
    finally:
        migrating.engine.dispose()
        with admin.connect() as conn:
            conn.execute(text("DROP DATABASE deadbug_migration_test WITH (FORCE)"))
        admin.dispose()


def test_accounts_on_kg_move_to_lb(db: Migrating) -> None:
    db.to("1daa62718829")
    db.run("INSERT INTO users (id, default_weight_unit) VALUES ('on-kg', 'kg'), ('on-lb', 'lb')")
    db.to("f0ab36ad35b5")
    assert db.rows("SELECT id, default_weight_unit::text FROM users ORDER BY id") == [
        ("on-kg", "lb"),
        ("on-lb", "lb"),
    ]
    db.run("INSERT INTO users (id) VALUES ('new')")
    assert db.rows("SELECT default_weight_unit::text FROM users WHERE id = 'new'") == [("lb",)]


def test_get_ready_on_the_old_default_moves_to_ten_seconds(db: Migrating) -> None:
    db.to("d4f8b2a6c9e1")
    db.run(
        """
        INSERT INTO users (id, default_lead_in_s, default_switch_sides_s)
        VALUES ('defaults', 5, 5), ('chosen', 7, 3)
        """
    )
    db.to("e7a3c5f1b8d2")
    assert db.rows(
        "SELECT id, default_lead_in_s, default_switch_sides_s FROM users ORDER BY id"
    ) == [("chosen", 7, 3), ("defaults", 10, 10)]


def test_running_plans_move_to_sunday_weeks_and_back(db: Migrating) -> None:
    db.to("e364397cdf16")
    db.run("INSERT INTO users (id) VALUES ('me')")
    plans = {name: str(uuid.uuid4()) for name in ("base", "short", "next")}

    def plan(name: str, starts_on: str, weeks: int) -> None:
        db.run(
            """
            INSERT INTO run_plans (id, user_id, name, starts_on, weeks)
            VALUES (:id, 'me', :name, :starts_on, :weeks)
            """,
            id=plans[name],
            name=name,
            starts_on=starts_on,
            weeks=weeks,
        )

    def item(name: str, week: int, weekday: int) -> None:
        db.run(
            """
            INSERT INTO run_plan_items (plan_id, week, weekday, position, kind, active_from)
            VALUES (:plan, :week, :weekday, 0, 'running', '2026-11-01')
            """,
            plan=plans[name],
            week=week,
            weekday=weekday,
        )

    # Monday-start weeks: weekday 0 is Monday.
    plan("base", "2026-11-30", 2)
    item("base", 0, 0)  # Monday 30 November
    item("base", 1, 6)  # Sunday 13 December, the plan's last day
    plan("short", "2027-01-04", 1)
    item("short", 0, 6)  # Sunday 10 January...
    plan("next", "2027-01-11", 1)  # ...the day before "next" starts

    def items(name: str) -> list[tuple[int, int]]:
        return db.rows(
            """
            SELECT week, weekday FROM run_plan_items
            WHERE plan_id = :plan AND deleted_at IS NULL ORDER BY week, weekday
            """,
            plan=plans[name],
        )

    def plan_row(name: str) -> tuple[Any, ...]:
        [row] = db.rows(
            "SELECT starts_on::text, weeks FROM run_plans WHERE id = :id", id=plans[name]
        )
        return row

    db.to("5c1d2a7e9b40")
    # Sunday-start weeks: every run keeps its date.
    assert plan_row("base") == ("2026-11-29", 3)  # a week added for the last Sunday
    assert items("base") == [(0, 1), (2, 0)]
    # "next" now starts on that Sunday, so "short" gets no extra week.
    assert plan_row("next") == ("2027-01-10", 1)
    assert plan_row("short") == ("2027-01-03", 1)
    assert items("short") == [(1, 0)]
    # A run added since on the first Sunday, before the old Monday start.
    item("base", 0, 0)

    db.to("e364397cdf16", down=True)
    # The extra week stays: going back can't tell it was added on the way up, and an
    # empty week at the end changes no run's date.
    assert plan_row("base") == ("2026-11-30", 3)
    assert items("base") == [(0, 0), (1, 6)]
    # The first-Sunday run has nowhere to go, so it's deleted, not left out of range.
    assert db.rows(
        """
        SELECT week, weekday FROM run_plan_items
        WHERE plan_id = :plan AND deleted_at IS NOT NULL
        """,
        plan=plans["base"],
    ) == [(0, 0)]
    assert plan_row("short")[0] == "2027-01-04"
    assert items("short") == [(0, 6)]


def test_going_back_before_resistances_keeps_band_exercises_valid(db: Migrating) -> None:
    db.to("9a4e7c30d51b")
    db.run("INSERT INTO users (id) VALUES ('me')")
    kind = str(uuid.uuid4())
    db.run(
        "INSERT INTO band_kinds (id, user_id, name, position) VALUES (:id, 'me', 'Loop', 0)",
        id=kind,
    )
    # Allowed now (it can also be done with dumbbells), not before.
    db.run(
        """
        INSERT INTO exercises
            (user_id, name, name_key, source, band_kind_id, tracks_weight, resistances,
             default_resistance)
        VALUES ('me', 'Row', 'row', 'custom', :kind, true, '{band,dumbbell}', 'band')
        """,
        kind=kind,
    )
    db.to("5c1d2a7e9b40", down=True)
    assert db.rows("SELECT tracks_weight FROM exercises WHERE name = 'Row'") == [(False,)]
