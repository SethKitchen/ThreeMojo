# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""How close a diet is to the DASH diet, which lowers the blood pressure.

- `DashIntake` holds the energy and the nine nutrients of a day.
- `dash_parts` rates each nutrient against its target.
- `dash_score` gives the sum, from 0 to 9.

DASH is for Dietary Approaches to Stop Hypertension: fruit, vegetables, whole
grains, beans, nuts and low-fat dairy, with little salt and saturated fat. The
targets are those of the diet of the trial. The score is that of Mellen and
others, Archives of Internal Medicine 168, 2008: a point for a nutrient at its
target, and half a point for one at the intermediate target. Adults of the
United States with a high blood pressure had 2.92 points on average, and 4.5
points or more count as in accord with DASH.
"""

from extensions.nutrition.digestion import KILOJOULE_PER_KILOCALORIE
from extensions.nutrition.foods import GRAM64, KILOJOULE64
from units.si import Energy64, Mass64

comptime DASH_PARTS = 9
"""The number of nutrients of the score."""
comptime DASH_ACCORD = 4.5
"""The score from which a diet counts as in accord with DASH."""
comptime MEAN_DASH_SCORE = 2.92
"""The mean score of adults with a high blood pressure in the United States,
from 1999 to 2004."""


@fieldwise_init
struct DashIntake(ImplicitlyCopyable, Movable):
    """The energy and the nutrients of a mean day."""

    var energy: Energy64
    """The energy of the food."""
    var saturated: Mass64
    """Saturated fat."""
    var fat: Mass64
    """All fat."""
    var protein: Mass64
    """Protein."""
    var cholesterol: Mass64
    """Cholesterol."""
    var fiber: Mass64
    """Fiber."""
    var magnesium: Mass64
    """Magnesium."""
    var calcium: Mass64
    """Calcium."""
    var potassium: Mass64
    """Potassium."""
    var sodium: Mass64
    """Sodium, with that of the salt shaker."""


@fieldwise_init
struct DashPart(ImplicitlyCopyable, Movable):
    """One nutrient of the score."""

    var name: String
    """The name of the nutrient."""
    var unit: String
    """The unit of the three amounts."""
    var amount: Float64
    """What the diet has."""
    var middle: Float64
    """The intermediate target, for half a point."""
    var target: Float64
    """The target, for a point."""

    def wants_more(self) -> Bool:
        """Return True if the target is a least amount.

        Returns:
            Whether more of the nutrient gives more points.
        """
        return self.target > self.middle

    def points(self) -> Float64:
        """Return the points of the nutrient.

        Returns:
            1 at the target, 0.5 at the intermediate one, and 0 before it.
        """
        var sign = 1.0 if self.wants_more() else -1.0
        if sign * (self.amount - self.target) >= 0:
            return 1
        if sign * (self.amount - self.middle) >= 0:
            return 0.5
        return 0


def dash_parts(intake: DashIntake) raises -> List[DashPart]:
    """Rate each nutrient of a diet against its target.

    Args:
        intake: The energy and the nutrients of a mean day.

    Returns:
        The nine nutrients, in the order of `DashIntake`. Fats and protein
        are in percent of the energy, and the others in an amount for each
        1000 kcal.

    Raises:
        Error: If the energy is not above 0 and finite, or a nutrient is
            negative or not finite.
    """
    if not (0 < intake.energy.value <= Float64.max_finite):
        raise Error("A DASH score needs a diet with energy")
    for mass in [
        intake.saturated,
        intake.fat,
        intake.protein,
        intake.cholesterol,
        intake.fiber,
        intake.magnesium,
        intake.calcium,
        intake.potassium,
        intake.sodium,
    ]:  # pragma: no branch
        if not (0 <= mass.value <= Float64.max_finite):
            raise Error("A nutrient must be finite and not negative")
    var thousands = (
        intake.energy.to(KILOJOULE64) / KILOJOULE_PER_KILOCALORIE / 1000
    )

    def share(mass: Mass64, kilocalories: Float64) {imm} -> Float64:
        # Percent of the energy, from the kilocalories of a gram.
        return mass.to(GRAM64) * kilocalories / (10 * thousands)

    def density(mass: Mass64) {imm} -> Float64:
        return mass.to(GRAM64) * 1000 / thousands

    var milligrams = String("mg/1000 kcal")
    return [
        DashPart(
            "saturated fat", "% of energy", share(intake.saturated, 9), 11, 6
        ),
        DashPart("fat", "% of energy", share(intake.fat, 9), 32, 27),
        DashPart("protein", "% of energy", share(intake.protein, 4), 16.5, 18),
        DashPart(
            "cholesterol", milligrams, density(intake.cholesterol), 107.1, 71.4
        ),
        DashPart(
            "fiber", "g/1000 kcal", density(intake.fiber) / 1000, 9.5, 14.8
        ),
        DashPart("magnesium", milligrams, density(intake.magnesium), 158, 238),
        DashPart("calcium", milligrams, density(intake.calcium), 402, 590),
        DashPart(
            "potassium", milligrams, density(intake.potassium), 1534, 2238
        ),
        DashPart("sodium", milligrams, density(intake.sodium), 1286, 1143),
    ]


def dash_score(intake: DashIntake) raises -> Float64:
    """Return how close a diet is to the DASH diet.

    Args:
        intake: The energy and the nutrients of a mean day.

    Returns:
        From 0 to 9 points, in steps of a half.

    Raises:
        Error: If the energy is not above 0 and finite, or a nutrient is
            negative or not finite.
    """
    var total = 0.0
    for part in dash_parts(intake):  # pragma: no branch
        total += part.points()
    return total
