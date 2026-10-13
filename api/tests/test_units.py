from decimal import Decimal

import pytest

from deadbug_api.models.enums import WeightUnit
from deadbug_api.units import from_kg, to_kg


@pytest.mark.parametrize("value", ["45", "2.5", "137.75", "0.01", "999.99", "0"])
@pytest.mark.parametrize("unit", [WeightUnit.lb, WeightUnit.kg])
def test_entered_weight_round_trips_exactly(value: str, unit: WeightUnit) -> None:
    assert from_kg(to_kg(Decimal(value), unit), unit) == Decimal(value)


def test_pounds_are_stored_in_kg() -> None:
    assert to_kg(Decimal("45"), WeightUnit.lb) == Decimal("20.4117")
    assert to_kg(Decimal("20"), WeightUnit.kg) == Decimal("20.0000")
