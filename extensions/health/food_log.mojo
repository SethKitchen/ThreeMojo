# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What a food log brings in a day, against what the body needs.

- `full_log_days` gives the energy of the days with a full log.
- `logged_intakes` gives each nutrient of the log, with its need and limit.
- `Intake.is_short` and `Intake.is_over` tell which ones to change.

Apps that log food write the nutrients of each meal to the Health app. Many
of them leave out the nutrients that they do not know. So a low number can be
a gap in the log, and not in the food. `Intake.days` tells how many days have
a number. Compare the energy of the log with `intake_from_weight` of `energy`
too: when the log has much less, it misses meals, and all its nutrients are
too low.

The needs are those of `extensions.nutrition`: of a man from 31 to 50 years,
apart from the protein and the iron, which follow the person.
"""

from extensions.health.daily import DayValues, daily_totals
from extensions.health.energy import measured_needs
from extensions.health.instant import Day
from extensions.health.records import HealthData
from extensions.health.signals import (
    EATEN_CARBOHYDRATE,
    EATEN_ENERGY,
    EATEN_IRON,
    EATEN_PROTEIN,
    Signal,
)
from extensions.nutrition.body_weight import (
    Adult,
    EnergyRate64,
    KILOCALORIE_PER_DAY,
    balance_energy,
)
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.plate import IRON_LIMIT
from extensions.nutrition.requirements import (
    CHOLINE,
    ESSENTIAL_FATS,
    Micronutrient,
    requirement,
    require_micronutrient,
)
from std.math import inf

comptime FULL_LOG = EnergyRate64(800, KILOCALORIE_PER_DAY)
"""The energy below which the log of a day is not complete. Studies of diet
leave out reports below 500 to 800 kcal."""
comptime _FIRST_SIGNAL = 32


@fieldwise_init
struct Intake(ImplicitlyCopyable, Movable):
    """How much of a nutrient a mean day of the log has."""

    var name: String
    """The name of the nutrient."""
    var unit: String
    """The unit of the amounts."""
    var amount: Float64
    """The mean of the days that have a number."""
    var least: Float64
    """The need of a day."""
    var most: Float64
    """The upper limit of a day, or infinity when there is none."""
    var days: Int
    """The number of days that have a number."""

    def is_short(self) -> Bool:
        """Return True if the log has less than the need.

        Returns:
            Whether the amount is below the need.
        """
        return self.amount < self.least

    def is_over(self) -> Bool:
        """Return True if the log has more than the limit.

        Returns:
            Whether the amount is above the limit.
        """
        return self.amount > self.most


def micronutrient_signal(
    micronutrient: Micronutrient,
) raises -> Optional[Signal]:
    """Return the signal that logs a micronutrient.

    Args:
        micronutrient: The micronutrient.

    Returns:
        The signal, in the unit of `requirement`. Nothing for choline and for
        the amino acids, which HealthKit does not have. The essential fats
        have the signal of polyunsaturated fat.

    Raises:
        Error: If the micronutrient is not valid.
    """
    require_micronutrient(micronutrient)
    if micronutrient == CHOLINE or micronutrient.value > ESSENTIAL_FATS.value:
        return None
    var skipped = 1 if micronutrient.value > CHOLINE.value else 0
    return Signal(_FIRST_SIGNAL + micronutrient.value - skipped)


def full_log_days(
    data: HealthData,
    order: List[Int],
    first: Day,
    last: Day,
    least: EnergyRate64 = FULL_LOG,
) raises -> DayValues:
    """Return the food energy of each day with a full log.

    Args:
        data: The records.
        order: The sources to use, the best one first. See
            `HealthData.source_order`.
        first: The first day.
        last: The last day, which counts too.
        least: The energy from which a log counts as full.

    Returns:
        The energy in kcal of the days that reach the limit.

    Raises:
        Error: If the days are not in order, or the order of the sources is
            not valid.
    """
    if last < first:
        raise Error("A food log needs days in order")
    var all = daily_totals(data, EATEN_ENERGY, order)
    var out = DayValues()
    for k in range(len(all.days)):
        if not (first <= all.days[k] <= last):
            continue
        if all.values[k] >= least.to(KILOCALORIE_PER_DAY):
            out.days.append(all.days[k])
            out.values.append(all.values[k])
    return out^


def logged_intakes(
    data: HealthData,
    order: List[Int],
    person: Adult,
    full: DayValues,
    least_days: Int = 3,
) raises -> List[Intake]:
    """Return each nutrient of a food log, with its need and its limit.

    Args:
        data: The records.
        order: The sources to use, the best one first.
        person: The person, for the needs of protein and iron.
        full: The days that count. See `full_log_days`.
        least_days: The fewest days with a number of a nutrient, from 1.

    Returns:
        The protein, the carbohydrate, the iron, and then the micronutrients
        of `requirements`. A nutrient on too few days is left out.

    Raises:
        Error: If the count is below 1, or the order of the sources is not
            valid.
    """
    if least_days < 1:
        raise Error("A mean of a food log needs one day or more")
    var out = List[Intake]()

    def add(
        name: String,
        unit: String,
        signal: Signal,
        least: Float64,
        most: Float64,
    ) raises {mut out, imm}:
        var all = daily_totals(data, signal, order)
        var total = 0.0
        var days = 0
        var at = 0
        for k in range(len(all.days)):
            while at < len(full.days) and full.days[at] < all.days[k]:
                at += 1
            if at < len(full.days) and full.days[at] == all.days[k]:
                total += all.values[k]
                days += 1
        if days >= least_days:
            out.append(
                Intake(name, unit, total / Float64(days), least, most, days)
            )

    var needs = measured_needs(person, balance_energy(person))
    var none = inf[DType.float64]()
    add("protein", "g", EATEN_PROTEIN, needs.amino_acids.to(GRAM64), none)
    add("carbohydrate", "g", EATEN_CARBOHYDRATE, needs.glucose.to(GRAM64), none)
    add("iron", "mg", EATEN_IRON, needs.iron.to(GRAM64) * 1000, IRON_LIMIT)
    for k in range(ESSENTIAL_FATS.value + 1):  # pragma: no branch
        var signal = micronutrient_signal(Micronutrient(k))
        if signal:
            var need = requirement(Micronutrient(k))
            add(need.name, need.unit, signal.value(), need.least, need.most)
    return out^
