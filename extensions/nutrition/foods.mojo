# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Food groups, diets, and the mortality of each food group by intake.

- `FoodGroup` names one of 14 food groups.
- `Diet` holds the intake of each group in a day. `typical_western_diet`,
  `feasible_diet` and `optimal_diet` give the three diets of the source.
- `food_hazard` gives the all-cause mortality hazard at an intake, relative
  to none, with the half width of its 95% interval.
- `evidence_score` gives the NutriGrade score of the evidence of a group.

Every number is from Fadnes, Okland, Haaland and Johansson, "Estimating
impact of food choices on life expectancy: A modeling study", PLOS Medicine
19(2), 2022, e1003889: the diets and the scores from its Methods, and the
hazards from its S1 Table, which collects dose-response meta-analyses. The
article has the CC BY 4.0 license. The hazard between two table intakes is
linear, as is a hazard that the table leaves out.

The hazards are associations from cohort studies. They do not prove a cause.
"""

from extensions.numerics.vector import zeros
from units.si import Energy64, Mass64
from units.quantity import Unit

comptime GRAM64 = Unit[0, 1, 0, 0, 0, DType.float64](0.001, "g")
"""One gram, with every digit of its factor."""
comptime KILOGRAM64 = Unit[0, 1, 0, 0, 0, DType.float64](1.0, "kg")
"""One kilogram."""
comptime KILOJOULE64 = Unit[2, 1, -2, 0, 0, DType.float64](1000.0, "kJ")
"""One kilojoule."""

comptime FOOD_GROUPS = 14
"""The number of food groups."""


@fieldwise_init
struct FoodGroup(Equatable, ImplicitlyCopyable, Writable):
    """One of the 14 food groups."""

    var value: Int
    """The number of the group, from 0 to 13."""

    def is_valid(self) -> Bool:
        """Return True if this names a food group.

        Returns:
            Whether the value is from 0 to 13.
        """
        return 0 <= self.value < FOOD_GROUPS


comptime WHOLE_GRAINS = FoodGroup(0)
comptime VEGETABLES = FoodGroup(1)
comptime FRUITS = FoodGroup(2)
comptime NUTS = FoodGroup(3)
comptime LEGUMES = FoodGroup(4)
comptime FISH = FoodGroup(5)
comptime EGGS = FoodGroup(6)
comptime DAIRY = FoodGroup(7)
comptime REFINED_GRAINS = FoodGroup(8)
comptime RED_MEAT = FoodGroup(9)
comptime PROCESSED_MEAT = FoodGroup(10)
comptime WHITE_MEAT = FoodGroup(11)
comptime SWEET_DRINKS = FoodGroup(12)
comptime ADDED_OILS = FoodGroup(13)


def require_food(group: FoodGroup) raises:
    """Refuse a value that is not a food group.

    Args:
        group: The group.

    Raises:
        Error: If the group is not valid.
    """
    if not group.is_valid():
        raise Error("A food group must be one of the 14 groups")


def food_name(group: FoodGroup) raises -> String:
    """Return the name of a food group.

    Args:
        group: The group.

    Returns:
        The name in lower case.

    Raises:
        Error: If the group is not valid.
    """
    require_food(group)
    var names: List[String] = [
        "whole grains",
        "vegetables",
        "fruits",
        "nuts",
        "legumes",
        "fish",
        "eggs",
        "milk and dairy",
        "refined grains",
        "red meat",
        "processed meat",
        "white meat",
        "sugar-sweetened drinks",
        "added plant oils",
    ]
    return names[group.value]


def evidence_score(group: FoodGroup) raises -> Float64:
    """Return the NutriGrade score of the evidence of a food group.

    A score below 4 is very low certainty, below 6 low, below 8 moderate,
    and 8 or more high.

    Args:
        group: The group. The source gives no score for added oils.

    Returns:
        The score, from 0 to 10.

    Raises:
        Error: If the group is not valid or has no score.
    """
    require_food(group)
    if group == ADDED_OILS:
        raise Error("The evidence of added oils has no score")
    var scores: List[Float64] = [
        8,
        5.8,
        5.8,
        7,
        6,
        7.75,
        3.8,
        6,
        5,
        6.5,
        7.5,
        2,
        5.5,
    ]
    return scores[group.value]


struct Diet(Copyable, Movable):
    """The intake of each food group in one day."""

    var grams: List[Float64]
    """The intake of each group in grams, in the order of `FoodGroup`."""

    def __init__(out self) raises:
        """Create a diet with no food.

        Raises:
            Error: Never.
        """
        self.grams = zeros(FOOD_GROUPS)

    def intake(self, group: FoodGroup) raises -> Mass64:
        """Return the intake of a group in a day.

        Args:
            group: The group.

        Returns:
            The mass, as fresh or prepared weight.

        Raises:
            Error: If the group is not valid.
        """
        require_food(group)
        return Mass64(self.grams[group.value], GRAM64)

    def set_intake(mut self, group: FoodGroup, intake: Mass64) raises:
        """Set the intake of a group in a day.

        Args:
            group: The group.
            intake: The mass, 0 or more and at most `intake_limit`.

        Raises:
            Error: If the group is not valid, or the intake is above the
                last intake that the source has a hazard for.
        """
        require_food(group)
        var grams = intake.to(GRAM64)
        _require_intake(group, grams)
        self.grams[group.value] = grams

    def with_intake(self, group: FoodGroup, intake: Mass64) raises -> Diet:
        """Return a copy of the diet with one intake changed.

        Args:
            group: The group.
            intake: The mass in a day.

        Returns:
            The changed diet.

        Raises:
            Error: If the group or the intake is out of range.
        """
        var out = self.copy()
        out.set_intake(group, intake)
        return out^

    def energy(self) -> Energy64:
        """Return the energy of the diet in a day.

        Returns:
            The sum over the groups of the intake times the energy density
            of the source.
        """
        var density: List[Float64] = [
            4,
            2,
            1.5,
            26,
            5,
            6,
            6,
            1.7,
            11,
            7,
            19,
            10,
            2,
            37,
        ]
        var total = 0.0
        for k in range(FOOD_GROUPS):  # pragma: no branch
            total += density[k] * self.grams[k]
        return Energy64(total, KILOJOULE64)


def _diet(var grams: List[Float64]) raises -> Diet:
    """Return a diet from the intakes of the source."""
    var out = Diet()
    out.grams = grams^
    return out^


def typical_western_diet() raises -> Diet:
    """Return the typical Western diet of the source, 8085 kJ a day.

    Returns:
        The diet.

    Raises:
        Error: Never.
    """
    return _diet([50, 250, 200, 0, 0, 50, 50, 300, 150, 100, 50, 75, 500, 25])


def feasible_diet() raises -> Diet:
    """Return the midpoint of the typical and the optimal diet.

    Returns:
        The diet, 7850 kJ a day.

    Raises:
        Error: Never.
    """
    return _diet(
        [137.5, 325, 300, 12.5, 100, 125, 37.5, 250, 100, 50, 25, 62.5, 250, 25]
    )


def optimal_diet() raises -> Diet:
    """Return the diet of the source beyond which no gain is seen.

    Returns:
        The diet, 7615 kJ a day.

    Raises:
        Error: Never.
    """
    return _diet([225, 400, 400, 25, 200, 200, 25, 200, 50, 0, 0, 50, 0, 25])


@fieldwise_init
struct FoodHazard(ImplicitlyCopyable, Movable):
    """The hazard of death at an intake, relative to no intake."""

    var ratio: Float64
    """The hazard ratio."""
    var spread: Float64
    """The half width of the 95% interval of the ratio."""


# A place that S1 Table leaves empty.
comptime _GAP = -1.0


def _curve(group: FoodGroup) -> List[Float64]:
    """Return the hazard ratios of a group at `_intakes`."""
    var curves: List[List[Float64]] = [
        [1, 0.935, 0.87, 0.8, 0.76, 0.72, 0.7, 0.7, 0.72, 0.72, 0.8, 0.8, 0.87],
        [
            1,
            0.965,
            0.93,
            0.87,
            0.835,
            0.8,
            0.785,
            0.77,
            0.76,
            0.76,
            0.75,
            0.75,
            0.75,
        ],
        [
            1,
            0.97,
            0.94,
            0.89,
            0.865,
            0.84,
            0.83,
            0.82,
            0.81,
            0.81,
            0.81,
            0.82,
            0.84,
        ],
        [1, 0.84, 0.86, 0.9, 0.95],
        [1, _GAP, _GAP, 0.9, _GAP, 0.8, _GAP, 0.75, 0.72, 0.71, 0.72],
        [1, _GAP, 0.95, 0.93, _GAP, 0.9, 0.88, 0.86, 0.86, 0.88, 0.9],
        [1, 0.98, 1.05, 1.3, _GAP, 1.5],
        [
            1,
            _GAP,
            _GAP,
            0.985,
            _GAP,
            0.97,
            _GAP,
            0.98,
            0.99,
            1.015,
            1.04,
            1.065,
            1.09,
        ],
        [1, _GAP, 0.94, 0.98, 1.03, 1.09, 1.16, 1.24, 1.4, 1.57],
        [1, 1.05, 1.09, 1.18, 1.3, 1.42, 1.54, 1.66, 1.9, 2.14, 2.38],
        [1, 1.1, 1.18, 1.3, 1.43, 1.57, 1.71, 1.85, 2.13, 2.41, 2.69],
        [1, 1, 1, 1, 1, 1, 1, 1, 1],
        [
            1,
            1.0075,
            1.015,
            1.03,
            1.045,
            1.06,
            1.07,
            1.08,
            1.1,
            1.12,
            1.14,
            1.16,
            1.18,
        ],
        [1, 1, 1, 1],
    ]
    return curves[group.value].copy()


def _spreads(group: FoodGroup) -> List[Float64]:
    """Return the half widths of the intervals of a group at `_intakes`."""
    var spreads: List[List[Float64]] = [
        [
            0,
            _GAP,
            0.01,
            0.02,
            0.03,
            0.04,
            0.05,
            0.06,
            0.08,
            0.1,
            0.12,
            0.14,
            0.16,
        ],
        [
            0,
            _GAP,
            0.015,
            0.025,
            0.04,
            0.05,
            0.05,
            0.05,
            0.05,
            0.05,
            0.06,
            0.07,
            0.08,
        ],
        [
            0,
            0,
            0.005,
            0.01,
            0.015,
            0.02,
            0.025,
            0.03,
            0.035,
            0.04,
            0.05,
            0.06,
            0.07,
        ],
        [0, 0.02, 0.04, 0.08, 0.12],
        [0, 0.015, 0.03, 0.05, 0.075, 0.1, 0.125, 0.15, 0.2, 0.25, 0.3],
        [0, 0.02, 0.025, 0.03, 0.04, 0.06, 0.08, 0.12, 0.16, 0.2, 0.25],
        [0, 0.06, 0.06, 0.07, 0.1, 0.15],
        [
            0,
            0.01,
            0.015,
            0.015,
            0.0175,
            0.02,
            0.02,
            0.02,
            0.02,
            0.025,
            0.03,
            0.035,
            0.04,
        ],
        [0, 0.03, 0.06, 0.07, 0.1, 0.13, 0.16, 0.19, 0.25, 0.31],
        [0, 0.005, 0.01, 0.02, 0.035, 0.05, 0.07, 0.12, 0.17, 0.22, 0.3],
        [0, 0.01, 0.02, 0.05, 0.1, 0.15, 0.2, 0.25, 0.32, 0.4, 0.5],
        [0, 0.05, 0.1, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45],
        [
            0,
            0.0125,
            0.025,
            0.05,
            0.055,
            0.06,
            0.065,
            0.07,
            0.08,
            0.09,
            0.1,
            0.11,
            0.14,
        ],
        [0, 0.05, 0.1, 0.2],
    ]
    return spreads[group.value].copy()


def _intakes() -> List[Float64]:
    """Return the intakes of the columns of S1 Table, in grams a day."""
    return [0, 25, 50, 100, 150, 200, 250, 300, 400, 500, 600, 700, 800]


def _limit(group: FoodGroup) -> Float64:
    """Return the last intake with a hazard, in grams."""
    return _intakes()[len(_curve(group)) - 1]


def intake_limit(group: FoodGroup) raises -> Mass64:
    """Return the largest intake that has a hazard in the source.

    Args:
        group: The group.

    Returns:
        The mass in a day, from 100 to 800 grams.

    Raises:
        Error: If the group is not valid.
    """
    require_food(group)
    return Mass64(_limit(group), GRAM64)


def _require_intake(group: FoodGroup, grams: Float64) raises:
    """Refuse an intake with no hazard."""
    if not (grams >= 0 and grams <= _limit(group)):
        raise Error(
            "An intake must be from 0 to ",
            _limit(group),
            " g a day of ",
            food_name(group),
        )


def _between(values: List[Float64], at: Float64) -> Float64:
    """Interpolate a row of S1 Table, and step over its gaps."""
    var intakes = _intakes()
    var left = 0
    var right = 0
    for k in range(len(values)):  # pragma: no branch
        if values[k] == _GAP:
            continue
        right = k
        if intakes[k] >= at:
            break
        left = k
    if left == right:
        return values[left]
    var share = (at - intakes[left]) / (intakes[right] - intakes[left])
    return values[left] + share * (values[right] - values[left])


def food_hazard(group: FoodGroup, intake: Mass64) raises -> FoodHazard:
    """Return the hazard of death at an intake, relative to none.

    Args:
        group: The group.
        intake: The mass in a day, from 0 to `intake_limit`.

    Returns:
        The hazard ratio and the half width of its interval.

    Raises:
        Error: If the group is not valid or the intake is out of range.
    """
    require_food(group)
    var grams = intake.to(GRAM64)
    _require_intake(group, grams)
    return FoodHazard(
        _between(_curve(group), grams), _between(_spreads(group), grams)
    )
