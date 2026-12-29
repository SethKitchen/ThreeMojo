# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What becomes of a food in the body, to the last gram.

`digest` splits a portion into the parts that the gut absorbs and the parts
that it does not. It then burns the absorbed parts completely and gives each
product: carbon dioxide, water, urea and sulfate. The mass that goes in is
the food and the oxygen. It is equal to the mass that comes out.

The compositions are the values per 100 g of the USDA National Nutrient
Database for Standard Reference, release 28. The database
gives no vitamin D for wild Atlantic salmon, so that value is a measurement of
fish from the North Sea. The shares that the gut absorbs
are the digestibility coefficients of the Atwater system. The formulas stand
for each class of nutrient: starch, glucose, triolein, and the mean protein
of Kleiber.

The model burns everything that the gut absorbs. A growing body, or one that
gains weight, keeps a part of it.
"""

from extensions.nutrition.foods import GRAM64, KILOJOULE64
from units.si import Energy64, Mass64

comptime FOODS = 16
"""The number of foods with a composition."""

comptime FERMENTED_FIBER = 0.7
"""The share of the fiber that microbes of the colon ferment."""

comptime KILOJOULE_PER_KILOCALORIE = 4.184
"""The kilojoules in one kilocalorie."""

comptime CARBON = 12.011
"""The molar mass of carbon, in grams."""
comptime HYDROGEN = 1.008
"""The molar mass of hydrogen, in grams."""
comptime NITROGEN = 14.007
"""The molar mass of nitrogen, in grams."""
comptime OXYGEN = 15.999
"""The molar mass of oxygen, in grams."""
comptime SULFUR = 32.06
"""The molar mass of sulfur, in grams."""


@fieldwise_init
struct Food(Equatable, ImplicitlyCopyable, Writable):
    """One food with a composition."""

    var value: Int
    """The number of the food, from 0 to 15."""

    def is_valid(self) -> Bool:
        """Return True if this names a food.

        Returns:
            Whether the value is from 0 to 15.
        """
        return 0 <= self.value < FOODS


comptime SPINACH = Food(0)
comptime BROCCOLI = Food(1)
comptime APPLE = Food(2)
comptime LENTILS = Food(3)
comptime WHOLE_WHEAT_BREAD = Food(4)
comptime SALMON = Food(5)
comptime WALNUTS = Food(6)
comptime MILK = Food(7)
comptime CHICKEN = Food(8)
comptime EGG = Food(9)
comptime OLIVE_OIL = Food(10)
comptime TAP_WATER = Food(11)
comptime WHITE_BREAD = Food(12)
comptime BEEF = Food(13)
comptime FRANKFURTER = Food(14)
comptime COLA = Food(15)


@fieldwise_init
struct Composition(ImplicitlyCopyable):
    """What 100 g of a food holds, in grams unless a field says otherwise."""

    var name: String
    """The name, with the state of the food."""
    var portion: String
    """The name of a usual portion."""
    var portion_mass: Mass64
    """The mass of that portion."""
    var water: Float64
    """Water."""
    var protein: Float64
    """Protein."""
    var fat: Float64
    """Fat."""
    var ash: Float64
    """Minerals."""
    var carbohydrate: Float64
    """Carbohydrate by difference, with the fiber."""
    var fiber: Float64
    """Fiber."""
    var sugars: Float64
    """Sugars."""
    var iron: Float64
    """Iron, in milligrams."""
    var dha: Float64
    """The omega-3 fat DHA, in milligrams. Only salmon has a value here."""
    var energy: Energy64
    """The energy that the body gets, by the Atwater system."""
    var saturated: Float64
    """Saturated fat."""
    var monounsaturated: Float64
    """Monounsaturated fat."""
    var polyunsaturated: Float64
    """Polyunsaturated fat."""
    var vitamin_d: Float64
    """Vitamin D, in micrograms."""
    var protein_absorbed: Float64
    """The share of the protein that the gut absorbs."""
    var fat_absorbed: Float64
    """The share of the fat that the gut absorbs."""

    def starch(self) -> Float64:
        """Return the carbohydrate that is not fiber or sugar.

        In a leaf, a part of this is organic acid and not starch.

        Returns:
            Grams in 100 g of the food.
        """
        return max(self.carbohydrate - self.fiber - self.sugars, 0.0)


def require_known_food(food: Food) raises:
    """Refuse a value that is not a food.

    Args:
        food: The food.

    Raises:
        Error: If the food is not valid.
    """
    if not food.is_valid():
        raise Error("A food must be one of the 16 foods with a composition")


def composition(food: Food) raises -> Composition:
    """Return what a food holds.

    Args:
        food: The food.

    Returns:
        The composition of 100 g.

    Raises:
        Error: If the food is not valid.
    """
    require_known_food(food)

    var names: List[String] = [
        "raw spinach",
        "raw broccoli",
        "raw apple with skin",
        "boiled lentils",
        "whole-wheat bread",
        "cooked wild salmon",
        "walnuts",
        "whole milk",
        "roasted chicken breast",
        "egg",
        "olive oil",
        "tap water",
        "white bread",
        "broiled ground beef",
        "beef frankfurter",
        "cola",
    ]
    var portions: List[String] = [
        "cup",
        "cup",
        "apple",
        "cup",
        "slice",
        "3 oz serving",
        "cup",
        "cup",
        "cup",
        "egg",
        "tablespoon",
        "cup",
        "slice",
        "3 oz serving",
        "frankfurter",
        "can",
    ]
    var masses: List[Float64] = [
        30,
        91,
        182,
        198,
        32,
        85,
        117,
        244,
        140,
        50,
        13.5,
        237,
        29,
        85,
        50,
        370,
    ]
    # Water, protein, fat, ash, carbohydrate, fiber, sugars, iron, DHA, the
    # shares of protein and fat that the gut absorbs, and kilocalories.
    var table: List[List[Float64]] = [
        [91.4, 2.86, 0.39, 1.72, 3.63, 2.2, 0.42, 2.71, 0, 0.65, 0.9, 23],
        [89.3, 2.82, 0.37, 0.87, 6.64, 2.6, 1.7, 0.73, 0, 0.65, 0.9, 34],
        [85.56, 0.26, 0.17, 0.19, 13.81, 2.4, 10.39, 0.12, 0, 0.85, 0.9, 52],
        [69.64, 9.02, 0.38, 0.83, 20.13, 7.9, 1.8, 3.33, 0, 0.78, 0.9, 116],
        [39.01, 12.45, 3.5, 2.32, 42.71, 6, 4.34, 2.47, 0, 0.92, 0.95, 252],
        [59.62, 25.44, 8.13, 3.26, 0, 0, 0, 1.03, 1429, 0.97, 0.95, 182],
        [4.07, 15.23, 65.21, 1.78, 13.71, 6.7, 2.61, 2.91, 0, 0.78, 0.9, 654],
        [88.13, 3.15, 3.25, 0.67, 4.8, 0, 4.8, 0.03, 0, 0.97, 0.95, 61],
        [65.26, 31.02, 3.57, 1.06, 0, 0, 0, 1.04, 0, 0.97, 0.95, 165],
        [76.15, 12.56, 9.51, 1.06, 0.72, 0, 0.37, 1.75, 0, 0.97, 0.95, 143],
        [0, 0, 100, 0, 0, 0, 0, 0.56, 0, 0.92, 0.95, 884],
        [100, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0],
        [36.42, 8.85, 3.33, 1.98, 49.42, 2.7, 5.67, 3.61, 0, 0.92, 0.95, 266],
        [55.99, 25.75, 17.78, 1, 0, 0, 0, 2.48, 0, 0.97, 0.95, 270],
        [53.94, 11.16, 28.3, 3.24, 3.36, 0, 1.31, 1.2, 0, 0.97, 0.95, 316],
        [89.36, 0, 0.25, 0.04, 10.36, 0, 9.94, 0.02, 0, 0.92, 0.95, 42],
    ]
    # Saturated, monounsaturated and polyunsaturated fat, and vitamin D.
    var fats: List[List[Float64]] = [
        [0.063, 0.01, 0.165, 0],
        [0.039, 0.011, 0.038, 0],
        [0.028, 0.007, 0.051, 0],
        [0.053, 0.064, 0.175, 0],
        [0.722, 0.62, 1.592, 0],
        [1.257, 2.697, 3.256, 9.4],
        [6.126, 8.933, 47.174, 0],
        [1.865, 0.812, 0.195, 1.3],
        [1.01, 1.24, 0.77, 0.1],
        [3.126, 3.658, 1.911, 2],
        [13.808, 72.961, 10.523, 0],
        [0, 0, 0, 0],
        [0.698, 0.599, 1.602, 0],
        [6.764, 7.895, 0.517, 0],
        [10.979, 12.048, 0.765, 0.9],
        [0, 0, 0, 0],
    ]
    ref fat = fats[food.value]
    ref row = table[food.value]
    return Composition(
        names[food.value],
        portions[food.value],
        Mass64(masses[food.value], GRAM64),
        row[0],
        row[1],
        row[2],
        row[3],
        row[4],
        row[5],
        row[6],
        row[7],
        row[8],
        Energy64(row[11] * KILOJOULE_PER_KILOCALORIE, KILOJOULE64),
        fat[0],
        fat[1],
        fat[2],
        fat[3],
        row[9],
        row[10],
    )


@fieldwise_init
struct Formula(ImplicitlyCopyable):
    """The atoms in one unit of a substance."""

    var carbon: Float64
    """Carbon atoms."""
    var hydrogen: Float64
    """Hydrogen atoms."""
    var nitrogen: Float64
    """Nitrogen atoms."""
    var oxygen: Float64
    """Oxygen atoms."""
    var sulfur: Float64
    """Sulfur atoms."""

    def molar_mass(self) -> Float64:
        """Return the mass of one mole.

        Returns:
            Grams for each mole.
        """
        return (
            self.carbon * CARBON
            + self.hydrogen * HYDROGEN
            + self.nitrogen * NITROGEN
            + self.oxygen * OXYGEN
            + self.sulfur * SULFUR
        )


comptime GLUCOSE_FORMULA = Formula(6, 12, 0, 6, 0)
"""Glucose, C6H12O6."""
comptime STARCH_FORMULA = Formula(6, 10, 0, 5, 0)
"""One link of starch or fiber, C6H10O5."""
comptime FAT_FORMULA = Formula(57, 104, 0, 6, 0)
"""Triolein, C57H104O6."""
comptime PROTEIN_FORMULA = Formula(100, 159, 26, 32, 0.7)
"""The mean protein of Kleiber, C100H159N26O32S0.7."""
comptime CARBON_DIOXIDE_FORMULA = Formula(1, 0, 0, 2, 0)
"""Carbon dioxide, CO2."""
comptime WATER_FORMULA = Formula(0, 2, 0, 1, 0)
"""Water, H2O."""
comptime OXYGEN_FORMULA = Formula(0, 0, 0, 2, 0)
"""Oxygen, O2."""
comptime UREA_FORMULA = Formula(1, 4, 2, 1, 0)
"""Urea, CH4N2O."""
comptime SULFURIC_ACID_FORMULA = Formula(0, 2, 0, 4, 1)
"""Sulfuric acid, H2SO4, the acid of urinary sulfate."""


@fieldwise_init
struct Combustion(ImplicitlyCopyable):
    """The masses of one complete oxidation in the body."""

    var oxygen: Mass64
    """The oxygen that the reaction uses."""
    var carbon_dioxide: Mass64
    """The carbon dioxide that it makes."""
    var water: Mass64
    """The water that it makes."""
    var urea: Mass64
    """The urea that carries the nitrogen."""
    var sulfate: Mass64
    """The sulfur, as sulfuric acid."""


def oxidize(formula: Formula, mass: Mass64) raises -> Combustion:
    """Burn a substance as the body does, with its nitrogen in urea.

    Args:
        formula: The atoms of the substance.
        mass: How much of it burns.

    Returns:
        The oxygen in and the products out.

    Raises:
        Error: If the mass is negative or not finite, or the formula has no
            mass.
    """
    _require_mass(mass)
    var molar = formula.molar_mass()
    if not molar > 0:
        raise Error("A formula must have at least one atom")
    var urea = formula.nitrogen / 2
    var acid = formula.sulfur
    var gas = formula.carbon - urea
    var water = (formula.hydrogen - 4 * urea - 2 * acid) / 2
    var oxygen = (2 * gas + water + urea + 4 * acid - formula.oxygen) / 2
    var moles = mass.value / molar
    return Combustion(
        Mass64(moles * oxygen * OXYGEN_FORMULA.molar_mass()),
        Mass64(moles * gas * CARBON_DIOXIDE_FORMULA.molar_mass()),
        Mass64(moles * water * WATER_FORMULA.molar_mass()),
        Mass64(moles * urea * UREA_FORMULA.molar_mass()),
        Mass64(moles * acid * SULFURIC_ACID_FORMULA.molar_mass()),
    )


def glucose_energy(mass: Mass64) -> Energy64:
    """Return the energy that glucose gives when it burns completely.

    Args:
        mass: The mass of the glucose.

    Returns:
        The energy, at 2805 kJ for each mole.
    """
    var moles = mass.to(GRAM64) / GLUCOSE_FORMULA.molar_mass()
    return Energy64(2805 * moles, KILOJOULE64)


def glucose_for(energy: Energy64) -> Mass64:
    """Return the glucose that gives an energy when it burns completely.

    Args:
        energy: The energy.

    Returns:
        The mass of glucose.
    """
    var moles = energy.to(KILOJOULE64) / 2805
    return Mass64(moles * GLUCOSE_FORMULA.molar_mass(), GRAM64)


@fieldwise_init
struct FoodFate(ImplicitlyCopyable):
    """What becomes of one portion of a food."""

    var food: Mass64
    """The food that was eaten."""
    var oxygen: Mass64
    """The oxygen from the air that burns the absorbed part."""
    var glucose: Mass64
    """The glucose that the starch and the sugars become."""
    var amino_acids: Mass64
    """The protein that the gut absorbs, as amino acids."""
    var fatty_acids: Mass64
    """The fat that the gut absorbs."""
    var fermented_fiber: Mass64
    """The fiber that microbes turn into short-chain fatty acids."""
    var food_water: Mass64
    """The water that was in the food."""
    var made_water: Mass64
    """The water that the oxidation makes."""
    var carbon_dioxide: Mass64
    """The carbon dioxide, which leaves by the breath."""
    var urea: Mass64
    """The urea, which leaves by the urine."""
    var sulfate: Mass64
    """The sulfate, which leaves by the urine."""
    var minerals: Mass64
    """The minerals, which leave by the urine and the stool."""
    var stool: Mass64
    """The dry solids that the gut does not absorb."""

    def mass_in(self) -> Mass64:
        """Return the food and the oxygen.

        Returns:
            The mass that goes in.
        """
        return Mass64(self.food.value + self.oxygen.value)

    def mass_out(self) -> Mass64:
        """Return the sum of everything that leaves.

        Returns:
            The mass that comes out. It is equal to the mass that goes in.
        """
        return Mass64(
            self.food_water.value
            + self.made_water.value
            + self.carbon_dioxide.value
            + self.urea.value
            + self.sulfate.value
            + self.minerals.value
            + self.stool.value
        )

    def glucose_share(self) -> Float64:
        """Return the glucose for each gram of food.

        Returns:
            The share, from 0 to about 1.1. It is 0 for no food.
        """
        if self.food.value == 0:
            return 0
        return self.glucose.value / self.food.value


def _require_mass(mass: Mass64) raises:
    """Refuse a mass that is negative or not finite.

    Args:
        mass: The mass.

    Raises:
        Error: If the mass is not usable.
    """
    if not (0 <= mass.value <= Float64.max_finite):
        raise Error("A mass must be finite and not negative")


def digest(food: Food, eaten: Mass64) raises -> FoodFate:
    """Follow a portion of a food until every gram has left the body.

    The gut absorbs 97 percent of the starch and the sugars. Microbes ferment
    `FERMENTED_FIBER` of the fiber, and the body burns what they make.

    Args:
        food: The food.
        eaten: The mass of the portion.

    Returns:
        The masses of each step and of each way out.

    Raises:
        Error: If the food is not valid, or the mass is negative or not
            finite.
    """
    var parts = composition(food)
    _require_mass(eaten)
    # The parts of the database add up to 100 g but for rounding, and the
    # difference would show as a loss of mass.
    var listed = (
        parts.water + parts.protein + parts.fat + parts.ash + parts.carbohydrate
    )
    var unit = eaten.value / listed
    var starch = Mass64(parts.starch() * 0.97 * unit)
    var sugars = Mass64(parts.sugars * 0.97 * unit)
    var protein = Mass64(parts.protein * parts.protein_absorbed * unit)
    var fat = Mass64(parts.fat * parts.fat_absorbed * unit)
    var fermented = Mass64(parts.fiber * FERMENTED_FIBER * unit)
    var burns: List[Combustion] = [
        oxidize(STARCH_FORMULA, starch),
        oxidize(GLUCOSE_FORMULA, sugars),
        oxidize(PROTEIN_FORMULA, protein),
        oxidize(FAT_FORMULA, fat),
        oxidize(STARCH_FORMULA, fermented),
    ]
    var oxygen = 0.0
    var gas = 0.0
    var water = 0.0
    var urea = 0.0
    var sulfate = 0.0
    for burn in burns:  # pragma: no branch
        oxygen += burn.oxygen.value
        gas += burn.carbon_dioxide.value
        water += burn.water.value
        urea += burn.urea.value
        sulfate += burn.sulfate.value
    var absorbed = (
        starch.value
        + sugars.value
        + protein.value
        + fat.value
        + fermented.value
    )
    var solids = (parts.protein + parts.fat + parts.carbohydrate) * unit
    # Each link of starch takes up one water when an enzyme cuts it.
    var cut = GLUCOSE_FORMULA.molar_mass() / STARCH_FORMULA.molar_mass()
    return FoodFate(
        eaten,
        Mass64(oxygen),
        Mass64(starch.value * cut + sugars.value),
        protein,
        fat,
        fermented,
        Mass64(parts.water * unit),
        Mass64(water),
        Mass64(gas),
        Mass64(urea),
        Mass64(sulfate),
        Mass64(parts.ash * unit),
        Mass64(solids - absorbed),
    )
