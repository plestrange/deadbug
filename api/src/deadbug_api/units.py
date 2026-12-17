"""Weight units. Weights are stored in kg with the unit they were entered in, so 45 lb
shows back as 45 lb while charts and comparisons use kg. The app has the same rules in
Dart."""

from decimal import ROUND_HALF_UP, Decimal

from deadbug_api.models.enums import WeightUnit

KG_PER_LB = Decimal("0.45359237")  # exact, by definition
STORED = Decimal("0.0001")  # numeric(9,4)
SHOWN = Decimal("0.01")  # what people enter and see


def to_kg(value: Decimal, unit: WeightUnit) -> Decimal:
    kg = value * KG_PER_LB if unit == WeightUnit.lb else value
    return kg.quantize(STORED, ROUND_HALF_UP)


def from_kg(kg: Decimal, unit: WeightUnit) -> Decimal:
    """Back to the entered unit. Exact for anything entered with up to 2 decimals."""
    value = kg / KG_PER_LB if unit == WeightUnit.lb else kg
    return value.quantize(SHOWN, ROUND_HALF_UP).normalize() + 0  # 45.00 -> 45


# A weight always has its unit: the schemas check it on the way in, and the database's
# *_has_unit constraints keep it so. These take both as they're stored, either maybe None.


def to_kg_or_none(value: Decimal | None, unit: WeightUnit | None) -> Decimal | None:
    if value is None:
        return None
    if unit is None:
        raise ValueError("A weight without a unit")
    return to_kg(value, unit)


def from_kg_or_none(kg: Decimal | None, unit: WeightUnit | None) -> Decimal | None:
    if kg is None:
        return None
    if unit is None:
        raise ValueError("A weight without a unit")
    return from_kg(kg, unit)
