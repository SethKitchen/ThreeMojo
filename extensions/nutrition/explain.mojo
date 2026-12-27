# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Why the diet with the longest life is what it is.

The long-life diet comes from studies that count deaths. The needs of the
cells come from chemistry. `explain_change` compares a diet with another one
of the same energy, and `explain_group` changes one food group of it. They
give

- the years of life between the two,
- the nutrients that fall below the needs of the cells,
- the change of LDL cholesterol, of blood pressure and of fiber, and
- the share of the change of mortality that each of those explains.

A share is a ratio of logarithms of hazards. LDL counts by the statin trials,
and blood pressure by the trials of drugs. Fiber counts by cohort studies,
which are the same kind of proof as the food studies. The fiber also lowers
LDL, so do not add the two shares. The part that no share covers has an unknown
cause, or is a fault of the food studies.
"""

from extensions.nutrition.blood import shift_between
from extensions.nutrition.digestion import Food
from extensions.nutrition.foods import (
    Diet,
    FoodGroup,
    GRAM64,
)
from extensions.nutrition.life_table import LifeTable
from extensions.nutrition.longevity import (
    ChangeModel,
    diet_hazard,
    years_gained,
)
from extensions.nutrition.plate import Plate, plate_of_diet
from extensions.nutrition.requirements import (
    FIBER,
    Micronutrient,
    POTASSIUM,
    SODIUM_SALT,
)
from std.math import log
from units.si import Duration64, Energy64, Mass64

comptime LDL_HAZARD = 0.90
"""The hazard of death for 1 mmol/L less LDL cholesterol, by the trials of
the Cholesterol Treatment Trialists (2010)."""
comptime PRESSURE_HAZARD = 0.87
"""The hazard of death for 10 mmHg less systolic blood pressure, by the
trials that Ettehad and others (2016) pooled."""
comptime FIBER_HAZARD = 0.90
"""The hazard of death for 10 g more fiber a day, by the cohort studies that
Yang and others (2015) pooled."""
comptime SODIUM_PRESSURE = 4.26 / (130 * 22.99e-3)
"""The mmHg for each gram of sodium, from the mean of the trials that Huang
and others (2020) pooled: 4.26 mmHg for 130 mmol."""
comptime POTASSIUM_PRESSURE = 0.5 / (50 * 39.098e-3)
"""The mmHg for each gram of potassium in people with a normal pressure: 0.5
mmHg for 50 mmol."""


@fieldwise_init
struct DietReason(Copyable, Movable):
    """What one diet has that another one has not."""

    var years: Duration64
    """The life expectancy that the diet has above the other one."""
    var lost: List[Micronutrient]
    """The nutrients that the diet has enough of, and the other one not."""
    var excess: List[Micronutrient]
    """The nutrients that only the other diet has too much of."""
    var ldl: Float64
    """The LDL cholesterol of the other diet above this one, in mg/dL."""
    var pressure: Float64
    """The systolic pressure of the other diet above this one, in mmHg."""
    var fiber: Mass64
    """The fiber of the other diet above this one."""
    var by_risk: Float64
    """The share of the change of mortality that LDL and pressure explain. It
    is below 0 when they go the other way, and 0 when the mortality does not
    change."""
    var by_fiber: Float64
    """The share that fiber explains, with the same rules."""


def pressure_step(before: Plate, after: Plate) raises -> Float64:
    """Return the change of systolic blood pressure between two diets.

    It counts the salt and the potassium of the foods. Salt from a shaker is
    not in the plates.

    Args:
        before: The plate of the old diet.
        after: The plate of the new diet.

    Returns:
        The change, in mmHg.

    Raises:
        Error: Never.
    """
    var sodium = after.content(SODIUM_SALT) - before.content(SODIUM_SALT)
    var potassium = after.content(POTASSIUM) - before.content(POTASSIUM)
    return (SODIUM_PRESSURE * sodium - POTASSIUM_PRESSURE * potassium) / 1000


def _only_in(
    first: List[Micronutrient], second: List[Micronutrient]
) -> List[Micronutrient]:
    """Return the nutrients of the first list that the second lacks."""
    var out = List[Micronutrient]()
    for one in first:
        if one not in second:
            out.append(one)
    return out^


def _share(part: Float64, whole: Float64) -> Float64:
    """Return a part of a whole, or 0 when there is no whole."""
    if whole == 0:
        return 0
    return part / whole


def explain_change(
    table: LifeTable,
    age: Int,
    diet: Diet,
    other: Diet,
    foods: List[Food],
    energy: Energy64,
) raises -> DietReason:
    """Return what a diet has that another one of the same energy has not.

    Args:
        table: The life table.
        age: The age in whole years at the change.
        diet: The diet to explain.
        other: The diet to compare it with.
        foods: The foods, as in `plate_of_diet`.
        energy: The energy of a day. The foods of both diets scale to it.

    Returns:
        The reasons.

    Raises:
        Error: If the age is out of range, or the foods give no energy.
    """
    var here = plate_of_diet(diet, foods, energy)
    var there = plate_of_diet(other, foods, energy)
    var ldl = shift_between(here, there).ldl_step()
    var pressure = pressure_step(here, there)
    var fiber = there.content(FIBER) - here.content(FIBER)
    var hazard = log(diet_hazard(diet, other))
    var risk = (
        -log(LDL_HAZARD) * ldl / 38.67 - log(PRESSURE_HAZARD) * pressure / 10
    )
    return DietReason(
        years_gained(table, age, other, diet, ChangeModel()),
        _only_in(there.shortages(), here.shortages()),
        _only_in(there.overages(), here.overages()),
        ldl,
        pressure,
        Mass64(fiber, GRAM64),
        _share(risk, hazard),
        _share(log(FIBER_HAZARD) * fiber / 10, hazard),
    )


def explain_group(
    table: LifeTable,
    age: Int,
    diet: Diet,
    group: FoodGroup,
    other: Mass64,
    foods: List[Food],
    energy: Energy64,
) raises -> DietReason:
    """Return what a diet gets from its intake of one food group.

    The other foods fill the energy that the change leaves.

    Args:
        table: The life table.
        age: The age in whole years at the change.
        diet: The diet to explain.
        group: The food group to change.
        other: The other intake of the group.
        foods: The foods, as in `plate_of_diet`.
        energy: The energy of a day.

    Returns:
        The reasons.

    Raises:
        Error: If the group, the intake or the age is out of range, or the
            foods give no energy.
    """
    return explain_change(
        table, age, diet, diet.with_intake(group, other), foods, energy
    )
