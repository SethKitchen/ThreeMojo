# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The years of life that a change of diet gives, by the Food4HealthyLife method.

- `diet_hazard` gives the hazard of death on one diet over another.
- `years_gained` gives the change of life expectancy of a diet change.
- `gain_interval` adds a 95% uncertainty interval, by random draws.
- `change_interval` does so for any list of hazard changes.
- `food_gains` does so for each food group alone, the largest gain first.
- `gain_image` plots gains as bars with their intervals.

The method is that of Fadnes and others, PLOS Medicine 19(2), 2022,
e1003889. The hazard ratios of the food groups multiply. The ratio of a
change is the hazard at the new intake over the hazard at the old one. The
effect grows in a straight line over 10 years. The ratio multiplies the
hazard of each year of a life table. See `foods` for the data.

The source does not say how its life table ends. A table that is closed at
age 100 gives its totals, and an open table gives larger ones: 14.1 years
and not 10.7 for the optimal diet of a woman of 20. `CLOSED_END` is the
default for that reason.

The result is an estimate for a population. It is not a forecast for one
person, and not medical advice. The hazards are associations: a food group
gets credit for each habit that goes with it and that the studies did not
adjust for.
"""

from extensions.imaging.overlay import draw_line
from extensions.imaging.transfer import Rgba
from extensions.numerics.noise import Xorshift64
from extensions.numerics.order import descending_order, sorted_values
from extensions.nutrition.foods import (
    Diet,
    FOOD_GROUPS,
    FoodGroup,
    FoodHazard,
    food_hazard,
)
from extensions.nutrition.life_table import CLOSED_END, LifeTable, TableEnd
from render.framebuffer import Color, Framebuffer
from std.math import floor
from units.si import Duration64, YEAR64

comptime MAX_DRAWS = 100000
"""The most random draws of one interval."""


struct ChangeModel(Copyable, Movable):
    """How a change of diet acts on the hazard of death."""

    var delay: Duration64
    """The time to the full effect."""
    var strength: Float64
    """The share of each hazard change that counts. 1 is the source value.
    The source varies it from 0.5 to 1.5 for overlap between the foods."""
    var end: TableEnd
    """What the life table does at its last age."""

    def __init__(
        out self,
        delay: Duration64 = Duration64(10, YEAR64),
        strength: Float64 = 1.0,
        end: TableEnd = CLOSED_END,
    ) raises:
        """Create a model.

        Args:
            delay: The time to the full effect, 0 or more.
            strength: The share of each hazard change, from 0 to 1.5.
            end: What the life table does at its last age.

        Raises:
            Error: If the strength or the end is out of range.
        """
        if not (strength >= 0 and strength <= 1.5):
            raise Error("The strength of a change must be from 0 to 1.5")
        if not end.is_valid():
            raise Error("The end of a life table must be open or closed")
        self.delay = delay
        self.strength = strength
        self.end = end


def adjusted_ratio(ratio: Float64, strength: Float64) -> Float64:
    """Return a hazard ratio with a share of its effect.

    Args:
        ratio: The hazard ratio. Positive.
        strength: The share, from 0 to 1.5.

    Returns:
        `1 - strength (1 - ratio)` for a ratio of 1 or less. A larger ratio
        is changed as its reciprocal is, as the source does.
    """
    if ratio > 1:
        return 1.0 / (1.0 - strength * (1.0 - 1.0 / ratio))
    return 1.0 - strength * (1.0 - ratio)


def food_ratio(
    group: FoodGroup, before: Diet, after: Diet, strength: Float64
) raises -> Float64:
    """Return the hazard ratio of a change of one food group.

    Args:
        group: The group.
        before: The diet before the change.
        after: The diet after it.
        strength: The share of the change that counts, from 0 to 1.5.

    Returns:
        The hazard on the new intake over the hazard on the old one.

    Raises:
        Error: If the group or an intake is out of range.
    """
    var old = food_hazard(group, before.intake(group))
    var new = food_hazard(group, after.intake(group))
    return adjusted_ratio(new.ratio / old.ratio, strength)


def diet_hazard(
    before: Diet, after: Diet, strength: Float64 = 1.0
) raises -> Float64:
    """Return the hazard of death on one diet over another.

    Args:
        before: The diet before the change.
        after: The diet after it.
        strength: The share of each change that counts, from 0 to 1.5.

    Returns:
        The product of the ratios of the food groups.

    Raises:
        Error: If an intake is out of range.
    """
    var ratio = 1.0
    for k in range(FOOD_GROUPS):  # pragma: no branch
        ratio *= food_ratio(FoodGroup(k), before, after, strength)
    return ratio


def years_gained(
    table: LifeTable, age: Int, before: Diet, after: Diet, model: ChangeModel
) raises -> Duration64:
    """Return the change of life expectancy of a diet change for life.

    Args:
        table: The life table of those on the diet before.
        age: The age in whole years at the change.
        before: The diet before the change.
        after: The diet after it.
        model: How the change acts.

    Returns:
        The time gained, negative for a loss.

    Raises:
        Error: If an argument is out of range.
    """
    return _gain(table, age, diet_hazard(before, after, model.strength), model)


def _gain(
    table: LifeTable, age: Int, ratio: Float64, model: ChangeModel
) raises -> Duration64:
    """Return the change of life expectancy of a hazard ratio."""
    return table.changed_expectancy(
        age, ratio, model.delay, model.end
    ) - table.expectancy(age, model.end)


@fieldwise_init
struct LifeGain(ImplicitlyCopyable, Movable):
    """A gain of life expectancy with its 95% uncertainty interval."""

    var gain: Duration64
    """The central estimate."""
    var low: Duration64
    """The 2.5th percentile of the draws."""
    var high: Duration64
    """The 97.5th percentile of the draws."""


def _draw(hazard: FoodHazard, mut source: Xorshift64) -> Float64:
    """Return a uniform draw from the interval of a hazard."""
    return source.between(
        hazard.ratio - hazard.spread, hazard.ratio + hazard.spread
    )


def _percentile(ordered: List[Float64], share: Float64) -> Float64:
    """Return a percentile of values in ascending order."""
    var place = share * Float64(len(ordered) - 1)
    var low = Int(floor(place))
    var high = min(low + 1, len(ordered) - 1)
    return ordered[low] + (place - Float64(low)) * (
        ordered[high] - ordered[low]
    )


@fieldwise_init
struct HazardChange(ImplicitlyCopyable, Movable):
    """The hazard of one food or habit, before and after a change."""

    var before: FoodHazard
    """The hazard before the change."""
    var after: FoodHazard
    """The hazard after it, against the same reference."""


def change_interval(
    table: LifeTable,
    age: Int,
    changes: List[HazardChange],
    model: ChangeModel,
    draws: Int,
    seed: UInt64,
) raises -> LifeGain:
    """Return the gain of some hazard changes with its uncertainty interval.

    The ratios of the changes multiply. Each draw takes each hazard, before
    and after, from a uniform distribution over its 95% interval.

    Args:
        table: The life table of those before the change.
        age: The age in whole years at the change.
        changes: The changes. With none of them the gain is 0. The ratios
            must be positive and larger than their spreads.
        model: How the change acts.
        draws: The number of draws, from 2 to 100000.
        seed: The seed of the draws, not 0.

    Returns:
        The central gain, and the 2.5th and 97.5th percentiles.

    Raises:
        Error: If an argument is out of range.
    """
    if draws < 2 or draws > MAX_DRAWS:
        raise Error("An interval takes from 2 to 100000 draws")
    for change in changes:
        for one in [change.before, change.after]:  # pragma: no branch
            if not (0 <= one.spread < one.ratio):
                raise Error("A hazard ratio must be larger than its spread")
    var source = Xorshift64(seed)
    var center = 1.0
    for change in changes:
        center *= adjusted_ratio(
            change.after.ratio / change.before.ratio, model.strength
        )
    var gains = List[Float64]()
    for _ in range(draws):  # pragma: no branch
        var ratio = 1.0
        for change in changes:
            ratio *= adjusted_ratio(
                _draw(change.after, source) / _draw(change.before, source),
                model.strength,
            )
        gains.append(_gain(table, age, ratio, model).to(YEAR64))
    var ordered = sorted_values(gains)
    return LifeGain(
        _gain(table, age, center, model),
        Duration64(_percentile(ordered, 0.025), YEAR64),
        Duration64(_percentile(ordered, 0.975), YEAR64),
    )


def gain_interval(
    table: LifeTable,
    age: Int,
    before: Diet,
    after: Diet,
    model: ChangeModel,
    draws: Int,
    seed: UInt64,
) raises -> LifeGain:
    """Return the gain of a diet change with its uncertainty interval.

    Each draw takes the hazard of each changed food, before and after, from
    a uniform distribution over its 95% interval. An intake that does not
    change has no uncertainty.

    Args:
        table: The life table of those on the diet before.
        age: The age in whole years at the change.
        before: The diet before the change.
        after: The diet after it.
        model: How the change acts.
        draws: The number of draws, from 2 to 100000. The source uses 200.
        seed: The seed of the draws, not 0.

    Returns:
        The central gain, and the 2.5th and 97.5th percentiles.

    Raises:
        Error: If an argument is out of range.
    """
    return change_interval(
        table, age, food_changes(before, after), model, draws, seed
    )


def food_changes(before: Diet, after: Diet) raises -> List[HazardChange]:
    """Return the hazard change of each food group that changes.

    Args:
        before: The diet before the change.
        after: The diet after it.

    Returns:
        One change for each food group with a new intake, in the order of the
        groups.

    Raises:
        Error: If an intake is out of range.
    """
    var out = List[HazardChange]()
    for k in range(FOOD_GROUPS):  # pragma: no branch
        if before.grams[k] == after.grams[k]:
            continue
        var group = FoodGroup(k)
        out.append(
            HazardChange(
                food_hazard(group, before.intake(group)),
                food_hazard(group, after.intake(group)),
            )
        )
    return out^


@fieldwise_init
struct FoodGain(ImplicitlyCopyable, Movable):
    """The gain of the change of one food group alone."""

    var group: FoodGroup
    """The food group."""
    var life: LifeGain
    """The gain and its interval."""


def food_gains(
    table: LifeTable,
    age: Int,
    before: Diet,
    after: Diet,
    model: ChangeModel,
    draws: Int,
    seed: UInt64,
) raises -> List[FoodGain]:
    """Return the gain of each food group alone, the largest first.

    The gains do not add up to the gain of the whole change: the hazards
    multiply, and a life gains less from each more change.

    Args:
        table: The life table of those on the diet before.
        age: The age in whole years at the change.
        before: The diet before the change.
        after: The diet after it.
        model: How the change acts.
        draws: The number of draws, from 2 to 100000.
        seed: The seed of the draws, not 0.

    Returns:
        One gain for each food group, in descending order.

    Raises:
        Error: If an argument is out of range.
    """
    var gains = List[FoodGain]()
    var keys = List[Float64]()
    for k in range(FOOD_GROUPS):  # pragma: no branch
        var group = FoodGroup(k)
        var changed = before.with_intake(group, after.intake(group))
        var life = gain_interval(
            table, age, before, changed, model, draws, seed
        )
        gains.append(FoodGain(group, life))
        keys.append(life.gain.to(YEAR64))
    var out = List[FoodGain]()
    for k in descending_order(keys):  # pragma: no branch
        out.append(gains[k])
    return out^


def gain_image(
    gains: List[LifeGain],
    colors: List[Rgba],
    low: Duration64,
    high: Duration64,
    width: Int,
    height: Int,
) raises -> Framebuffer:
    """Plot gains as horizontal bars, from the top down.

    A bar runs from 0 to the gain. A dark line across it is the interval. A
    light gray line marks each year.

    Args:
        gains: The gains, from 1 to 32.
        colors: The color of each bar.
        low: The time at the left edge, 0 or less.
        high: The time at the right edge, above 0, and at most 100 years
            above `low`.
        width: The width of the image, from 64 to 4096 pixels.
        height: The height of the image, from 64 to 4096 pixels.

    Returns:
        A white image. An interval that leaves the range is cut there.

    Raises:
        Error: If an argument is out of range.
    """
    if len(gains) == 0 or len(gains) > 32 or len(colors) != len(gains):
        raise Error("A gain plot needs 1 to 32 gains, with a color for each")
    if width < 64 or width > 4096 or height < 64 or height > 4096:
        raise Error("A gain plot is from 64 to 4096 pixels on each side")
    var left = low.to(YEAR64)
    var right = high.to(YEAR64)
    if not (left <= 0 and right > 0 and right - left <= 100):
        raise Error("A gain plot must hold 0 and at most 100 years")
    var image = Framebuffer(width, height, Color(255, 255, 255))
    var scale = Float64(width - 1) / (right - left)

    def column(years: Float64) {imm} -> Int:
        var clipped = min(max(years, left), right)
        return Int(floor((clipped - left) * scale + 0.5))

    var light = Rgba(0.84, 0.84, 0.86, 1)
    var dark = Rgba(0.16, 0.16, 0.2, 1)
    for year in range(
        Int(floor(left)) + 1, Int(floor(right)) + 1
    ):  # pragma: no branch
        var x = column(Float64(year))
        draw_line(image, x, 0, x, height - 1, light)
    var slot = Float64(height) / Float64(len(gains))
    for k in range(len(gains)):  # pragma: no branch
        var middle = Int(floor((Float64(k) + 0.5) * slot))
        var half = max(1, Int(floor(slot * 0.3)))
        var zero = column(0.0)
        var tip = column(gains[k].gain.to(YEAR64))
        for y in range(middle - half, middle + half + 1):  # pragma: no branch
            draw_line(image, zero, y, tip, y, colors[k])
        var start = column(gains[k].low.to(YEAR64))
        var stop = column(gains[k].high.to(YEAR64))
        draw_line(image, start, middle, stop, middle, dark)
        draw_line(image, start, middle - 1, start, middle + 1, dark)
        draw_line(image, stop, middle - 1, stop, middle + 1, dark)
    var zero = column(0.0)
    draw_line(image, zero, 0, zero, height - 1, dark)
    return image^
