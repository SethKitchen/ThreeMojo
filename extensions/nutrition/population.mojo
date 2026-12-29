# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A virtual population that changes its diet.

- `virtual_population` draws the diet of each person around a mean diet.
- `impact_fraction` gives the share of the deaths that a change avoids at
  its full effect: the potential impact fraction of PRIME and Health-GPS.
- `simulate_change` follows each person year by year on the old and on the
  new diet, and gives the survivors and the life years gained.

An intake has a lognormal distribution with the mean of the diet and one
coefficient of variation. That shape is an assumption of this module: no
intake is below 0, and few people eat far more than the mean.

A person keeps one exponential random number E for the whole life, and dies
when the sum of the hazard reaches E. The two runs use the same E, so their
difference has the noise of the change and not of the deaths. The hazards
are scaled so that the mean hazard of the start is that of the life table.

This is original code for the idea of PRIME (Scarborough and others, 2014)
and of Health-GPS (Imperial College London and INRAE). It has only deaths of
all causes, and none of their diseases, trends, costs or births.
"""

from extensions.numerics.noise import Xorshift64
from extensions.nutrition.foods import (
    Diet,
    FOOD_GROUPS,
    FoodGroup,
    GRAM64,
    intake_limit,
)
from extensions.nutrition.life_table import LifeTable, effect_at
from extensions.nutrition.longevity import ChangeModel, diet_hazard
from std.math import exp, log, sqrt
from units.si import Duration64, YEAR64

comptime MAX_PEOPLE = 1000000
"""The most people of one population."""


def virtual_population(
    mean: Diet, variation: Float64, people: Int, seed: UInt64
) raises -> List[Diet]:
    """Draw the diets of a population.

    Args:
        mean: The mean diet.
        variation: The standard deviation of an intake over its mean, from
            0 to 2.
        people: The number of people, from 1 to 1000000.
        seed: The seed of the draws, not 0.

    Returns:
        One diet for each person. An intake above the last one with a hazard
        is cut there, so the mean of a very spread intake is a little low.

    Raises:
        Error: If an argument is out of range.
    """
    if not (variation >= 0 and variation <= 2):
        raise Error("The variation of an intake must be from 0 to 2")
    if people < 1 or people > MAX_PEOPLE:
        raise Error("A population has from 1 to 1000000 people")
    var source = Xorshift64(seed)
    var spread = log(1.0 + variation * variation)
    var limits = List[Float64]()
    for k in range(FOOD_GROUPS):  # pragma: no branch
        limits.append(intake_limit(FoodGroup(k)).to(GRAM64))
    var out = List[Diet]()
    for _ in range(people):  # pragma: no branch
        var diet = Diet()
        for k in range(FOOD_GROUPS):  # pragma: no branch
            var factor = exp(sqrt(spread) * source.normal() - 0.5 * spread)
            diet.grams[k] = min(mean.grams[k] * factor, limits[k])
        out.append(diet^)
    return out^


def _absolute_hazard(diet: Diet) raises -> Float64:
    """Return the hazard of a diet over that of no food in any group."""
    return diet_hazard(Diet(), diet)


def _require_pairs(before: List[Diet], after: List[Diet]) raises:
    """Refuse two populations that do not pair."""
    if len(before) == 0 or len(before) != len(after):
        raise Error("Each person needs a diet before and a diet after")


def impact_fraction(before: List[Diet], after: List[Diet]) raises -> Float64:
    """Return the share of deaths that a change of diets avoids.

    Args:
        before: The diet of each person before the change.
        after: The diet of each person after it.

    Returns:
        `1 - sum(hazard after) / sum(hazard before)`, at the full effect.
        It is negative when the change adds deaths.

    Raises:
        Error: If the lists do not pair, or an intake is out of range.
    """
    _require_pairs(before, after)
    var old = 0.0
    var new = 0.0
    for k in range(len(before)):  # pragma: no branch
        old += _absolute_hazard(before[k])
        new += _absolute_hazard(after[k])
    return 1.0 - new / old


struct PopulationResult(Copyable, Movable):
    """The survivors of a population on two diets."""

    var alive_before: List[Int]
    """The people alive at each year from the start, on the old diets."""
    var alive_after: List[Int]
    """The people alive at each year from the start, on the new diets."""
    var gain: Duration64
    """The mean time that a person gains before the last age."""

    def __init__(out self, years: Int):
        """Create a result with no one alive.

        Args:
            years: The number of years.
        """
        self.alive_before = List[Int](length=years + 1, fill=0)
        self.alive_after = List[Int](length=years + 1, fill=0)
        self.gain = Duration64(0)


def _lifetime(
    hazards: List[Float64],
    limit: Float64,
    factor: Float64,
    ratio: Float64,
    delay: Float64,
    mut alive: List[Int],
) -> Float64:
    """Return the years that a person lives, and count each birthday."""
    var spent = 0.0
    alive[0] += 1
    for k in range(len(hazards)):  # pragma: no branch
        var rate = (
            hazards[k] * factor * effect_at(ratio, Float64(k) + 0.5, delay)
        )
        if spent + rate >= limit:
            return Float64(k) + (limit - spent) / rate
        spent += rate
        alive[k + 1] += 1
    return Float64(len(hazards))


def simulate_change(
    table: LifeTable,
    age: Int,
    before: List[Diet],
    after: List[Diet],
    model: ChangeModel,
    seed: UInt64,
) raises -> PopulationResult:
    """Follow a population of one age on two diets, to the last age.

    The table is closed at its last age, whatever the model says.

    Args:
        table: The life table of the population on the old diets.
        age: The age in whole years of each person at the change.
        before: The diet of each person before the change.
        after: The diet of each person after it.
        model: How the change acts.
        seed: The seed of the deaths, not 0.

    Returns:
        The survivors at each year, and the mean time gained.

    Raises:
        Error: If the lists do not pair, or an argument is out of range.
    """
    _require_pairs(before, after)
    var hazards: List[Float64] = [table.hazard(age)]
    for k in range(age + 1, len(table.deaths)):  # pragma: no branch
        hazards.append(table.hazard(k))
    var mean = 0.0
    var levels = List[Float64]()
    for k in range(len(before)):  # pragma: no branch
        levels.append(_absolute_hazard(before[k]))
        mean += levels[k] / Float64(len(before))
    var source = Xorshift64(seed)
    var delay = model.delay.to(YEAR64)
    var out = PopulationResult(len(hazards))
    var total = 0.0
    for k in range(len(before)):  # pragma: no branch
        var limit = source.exponential(1.0)
        var factor = levels[k] / mean
        var ratio = diet_hazard(before[k], after[k], model.strength)
        total -= _lifetime(hazards, limit, factor, 1.0, delay, out.alive_before)
        total += _lifetime(
            hazards, limit, factor, ratio, delay, out.alive_after
        )
    out.gain = Duration64(total / Float64(len(before)), YEAR64)
    return out^
