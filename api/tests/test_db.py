"""The app's own database connection."""

from deadbug_api.db import engine


def test_failures_dont_name_the_values_sent() -> None:
    """A failed statement's error goes to the server's log. With its values, a loop's would
    say where someone lives."""
    assert engine.hide_parameters
