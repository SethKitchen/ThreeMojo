# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The energy of a day: what the body uses, and what a person must eat.

- `measured_adult` joins a body to the active energy that a watch measures.
- `weight_trend` fits a line to the body weight.
- `intake_from_weight` tells how much a person eats, with no food log.
- `goal_intake` gives the energy that reaches a goal weight.
- `measured_needs` gives the needs of a day, for `plan_plate` of `plate`.

The body keeps its energy: what a person eats is what the body uses, plus
what it stores. With R the energy at rest, A the active energy, E the energy
of a kilogram of weight and w the weight,

    intake = (R + A + E dw/dt) / 0.9

The digestion of food takes the other tenth (Westerterp, Nutrition &
Metabolism 1:5, 2004). E comes from `tissue_energy` of `body_weight`.

This balance has one advantage over a food log: a person cannot forget to
write a meal down. Its weak part is the energy that a watch measures, which
is often wrong by more than 10 percent.
"""

from extensions.health.daily import DayValues
from extensions.health.instant import Day
from extensions.humanoid.sex import MALE, Sex
from extensions.numerics.distributions import student_t_quantile
from extensions.numerics.search import bisect
from extensions.nutrition.body_weight import (
    Adult,
    EnergyRate64,
    KILOCALORIE_PER_DAY,
    balance_energy,
    resting_energy,
    simulate_weight,
    tissue_energy,
)
from extensions.nutrition.foods import KILOGRAM64
from extensions.nutrition.needs import (
    DHA,
    DayNeeds,
    GLUCOSE,
    IRON,
    WATER,
    daily_intake,
)
from std.math import isfinite, sqrt
from units.quantity import Unit
from units.si import (
    DAY64,
    Duration64,
    Energy64,
    Length64,
    Mass64,
    MassFlowRate64,
    WEEK64,
    YEAR64,
)

comptime KILOGRAM_PER_WEEK = Unit[0, 1, -1, 0, 0, DType.float64](
    1.0 / 604800.0, "kg/week"
)
"""A kilogram in each week."""
comptime DIGESTION_SHARE = 0.1
"""The share of the energy of a day that the digestion takes."""
comptime LEAST_INTAKE = EnergyRate64(1000, KILOCALORIE_PER_DAY)
"""The least energy that `goal_intake` gives, as the Body Weight Planner of
the NIDDK does. A diet below it needs a physician."""
comptime MOST_INTAKE = EnergyRate64(8000, KILOCALORIE_PER_DAY)
"""The most energy that `goal_intake` tries."""
comptime LEAST_BODY_MASS_INDEX = 18.5
"""The body mass index in kg/m² below which a person is underweight."""
comptime PROTEIN_SHARE = 0.0008
"""The protein that an adult needs in a day, as a share of the body weight.
It is the allowance of 0.8 g for each kilogram."""
comptime CARBOHYDRATE_SHARE = 0.5
"""The share of the energy from carbohydrate in a usual diet."""


def measured_adult(
    sex: Sex,
    age: Duration64,
    height: Length64,
    weight: Mass64,
    active: EnergyRate64,
) raises -> Adult:
    """Return an adult with the activity that a watch measures.

    Args:
        sex: The sex.
        age: The age, from 18 to 100 years.
        height: The height, from 1.2 to 2.5 m.
        weight: The body weight, from 30 to 400 kg.
        active: The active energy of a mean day. 0 or more and finite. See
            `ACTIVE_ENERGY` of `signals`.

    Returns:
        The adult. The activity level is `(R + A) / (0.9 R)`, held in the
        range of `Adult`, 1.2 to 2.6.

    Raises:
        Error: If an argument is out of range.
    """
    var still = Adult(sex, age, height, weight, 1.2)
    if not (0 <= active.value <= Float64.max_finite):
        raise Error("An active energy must be 0 or more and finite")
    var rest = resting_energy(still).value
    var level = (rest + active.value) / ((1 - DIGESTION_SHARE) * rest)
    return Adult(sex, age, height, weight, min(max(level, 1.2), 2.6))


@fieldwise_init
struct WeightTrend(ImplicitlyCopyable, Movable):
    """The line through the body weight of some days."""

    var weight: Mass64
    """The weight of the line on the last day. It is steadier than a reading
    of the scale."""
    var rate: MassFlowRate64
    """The change in a time, negative for a loss."""
    var low: MassFlowRate64
    """The low end of the 95% interval of the change."""
    var high: MassFlowRate64
    """The high end."""
    var days: Int
    """The number of days with a weight."""


def weight_trend(
    weights: DayValues, first: Day, last: Day, least_days: Int = 5
) raises -> Optional[WeightTrend]:
    """Fit a line to the body weight by least squares.

    Use three weeks or more. The water of the body moves the weight of one
    day by a kilogram, and the line needs many days to see through it. This
    water stays for some days, so the true interval is a little wider than
    that of the fit.

    Args:
        weights: The weight of each day in kg. See `daily_means` of `daily`.
        first: The first day.
        last: The last day, which counts too.
        least_days: The fewest days with a weight, from 3.

    Returns:
        The trend, or nothing when too few days have a weight.

    Raises:
        Error: If the days are not in order, or the count is below 3.
    """
    if last < first or least_days < 3:
        raise Error("A trend needs days in order, and 3 days or more")
    var times = List[Float64]()
    var masses = List[Float64]()
    for k in range(len(weights.days)):
        if first <= weights.days[k] <= last:
            times.append(Float64(weights.days[k].value - last.value))
            masses.append(weights.values[k])
    var count = len(times)
    if count < least_days:
        return None
    var n = Float64(count)
    var mean_time = 0.0
    var mean_mass = 0.0
    for k in range(count):  # pragma: no branch
        mean_time += times[k] / n
        mean_mass += masses[k] / n
    var spread = 0.0
    var shared = 0.0
    for k in range(count):  # pragma: no branch
        spread += (times[k] - mean_time) ** 2
        shared += (times[k] - mean_time) * (masses[k] - mean_mass)
    var slope = shared / spread
    var left = 0.0
    for k in range(count):  # pragma: no branch
        left += (masses[k] - mean_mass - slope * (times[k] - mean_time)) ** 2
    var half = student_t_quantile(0.975, n - 2) * sqrt(left / (n - 2) / spread)
    var day = Duration64(1, DAY64).value
    return WeightTrend(
        Mass64(mean_mass - slope * mean_time, KILOGRAM64),
        MassFlowRate64(slope / day),
        MassFlowRate64((slope - half) / day),
        MassFlowRate64((slope + half) / day),
        count,
    )


@fieldwise_init
struct IntakeEstimate(ImplicitlyCopyable, Movable):
    """The energy that a person eats, from the weight."""

    var energy: EnergyRate64
    """The estimate."""
    var low: EnergyRate64
    """The low end of its 95% interval, 0 or more."""
    var high: EnergyRate64
    """The high end."""


def intake_from_weight(
    person: Adult,
    trend: WeightTrend,
    fat: Mass64,
    error: Float64 = 0.1,
) raises -> IntakeEstimate:
    """Return the energy that a person eats in a day, from the weight.

    Args:
        person: The person, with the activity of the same days. See
            `measured_adult`.
        trend: The trend of the weight. See `weight_trend`.
        fat: The fat mass, from a measurement or `fat_mass` of `body_weight`.
        error: The standard error of the energy that the body uses, as a
            share of it. From 0 to 1. For one person, the method has an error
            of 215 kcal in a day, about a tenth (Sanghvi and others, American
            Journal of Clinical Nutrition 102, 2015).

    Returns:
        The estimate. Its interval holds the error of the trend and the error
        of the energy that the body uses.

    Raises:
        Error: If the fat mass or the error is out of range.
    """
    if not (0 <= error <= 1):
        raise Error("The error of an expenditure must be from 0 to 1")
    var stored = tissue_energy(fat).value / (1 - DIGESTION_SHARE)
    var used = balance_energy(person).value
    var intake = used + stored * trend.rate.value
    var half = sqrt(
        (stored * 0.5 * (trend.high.value - trend.low.value)) ** 2
        + (1.96 * error * used) ** 2
    )
    return IntakeEstimate(
        EnergyRate64(max(intake, 0.0)),
        EnergyRate64(max(intake - half, 0.0)),
        EnergyRate64(max(intake + half, 0.0)),
    )


def body_mass_index(weight: Mass64, height: Length64) raises -> Float64:
    """Return the weight over the square of the height.

    Args:
        weight: The body weight. Above 0 and finite.
        height: The height. Above 0 and finite.

    Returns:
        The index in kg/m². 18.5 to 25 is normal for most adults.

    Raises:
        Error: If an argument is out of range.
    """
    if not (0 < weight.value <= Float64.max_finite):
        raise Error("A body weight must be above 0 and finite")
    if not (0 < height.value <= Float64.max_finite):
        raise Error("A height must be above 0 and finite")
    return weight.to(KILOGRAM64) / (height.value * height.value)


def goal_intake(
    person: Adult,
    goal: Mass64,
    time: Duration64,
    carbohydrate: Float64 = CARBOHYDRATE_SHARE,
) raises -> EnergyRate64:
    """Return the energy in a day that brings the weight to a goal.

    The model of `simulate_weight` follows the weight, so the answer knows
    that a lighter body uses less energy. The old rule of 3500 kcal for each
    pound does not, and it promises too much.

    Args:
        person: The person, whose weight is steady at the start.
        goal: The goal weight.
        time: The time to reach it, from 1 week to 5 years.
        carbohydrate: The share of the energy from carbohydrate, in (0, 1].

    Returns:
        The energy of each day until the goal. It then needs a new value to
        hold the weight: `balance_energy` of the new body.

    Raises:
        Error: If an argument is out of range, the goal is a body mass index
            below 18.5, or the goal needs less than 1000 or more than 8000
            kcal in a day.
    """
    if not (Duration64(1, WEEK64).value <= time.value):
        raise Error("A goal weight needs a week or more")
    if not (time.value <= Duration64(5, YEAR64).value):
        raise Error("A goal weight must be 5 years away at most")
    if body_mass_index(goal, person.height) < LEAST_BODY_MASS_INDEX:
        raise Error("This goal is underweight: a body mass index below 18.5")
    var now = balance_energy(person).value

    def misses(intake: Float64) raises {imm} -> Bool:
        var history = simulate_weight(
            person,
            EnergyRate64(intake - now),
            carbohydrate,
            carbohydrate,
            Mass64(0),
            Duration64(1, DAY64),
            time,
        )
        return history.weight(len(history.times) - 1).value < goal.value

    if not misses(LEAST_INTAKE.value):
        raise Error("This goal needs less than 1000 kcal a day: take longer")
    if misses(MOST_INTAKE.value):
        raise Error("This goal needs more than 8000 kcal a day: take longer")
    return EnergyRate64(
        bisect(LEAST_INTAKE.value, MOST_INTAKE.value, 24, misses)
    )


def measured_needs(
    person: Adult, energy: EnergyRate64, sweat: Mass64 = Mass64(0)
) raises -> DayNeeds:
    """Return what food and drink must bring to a person in one day.

    Args:
        person: The person. See `measured_adult`.
        energy: The energy to eat in a day, above 0 and finite: that of
            `balance_energy` to hold the weight, or of `goal_intake` to
            change it.
        sweat: The sweat of the exercise of the day, from 0 to 20 kg. The
            loss of weight over a workout, plus the drinks in it, is a good
            measure.

    Returns:
        The needs, for `plan_plate` of `plate`. The protein follows the body
        weight, and the iron and water follow the sex. Above the age of 50, a
        woman needs as much iron as a man.

    Raises:
        Error: If the energy or the sweat is out of range.
    """
    if not (energy.value > 0) or not isfinite(energy.value):
        raise Error("The energy of a day must be above 0 and finite")
    if not (0 <= sweat.value <= 20):
        raise Error("The sweat must be from 0 to 20 kg")
    var iron = MALE if person.age.to(YEAR64) > 50 else person.sex
    return DayNeeds(
        Energy64(energy.value * Duration64(1, DAY64).value),
        daily_intake(GLUCOSE, person.sex),
        Mass64(daily_intake(WATER, person.sex).value + sweat.value),
        Mass64(person.weight.value * PROTEIN_SHARE),
        daily_intake(IRON, iron),
        daily_intake(DHA, person.sex),
    )
