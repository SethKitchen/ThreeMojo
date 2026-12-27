# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The vitamins, minerals and fats that a day of food must bring, and why.

`requirement` gives the amount for a man, the limit and the job of each in a
cell. `food_content` gives how much of it a food holds. Biotin, iodine,
chromium and molybdenum are not here, because the food database does not list
them.

The amounts are the Dietary Reference Intakes of the National Academies, with
the 2019 value for potassium. The contents are those of the USDA National
Nutrient Database for Standard Reference, release 28.
"""

from extensions.nutrition.digestion import FOODS, Food, require_known_food
from std.math import inf

comptime MICRONUTRIENTS = 24
"""The number of micronutrients."""


@fieldwise_init
struct Micronutrient(Equatable, ImplicitlyCopyable, Writable):
    """One thing that the body needs beside fuel, protein, iron and water."""

    var value: Int
    """The number of the micronutrient, from 0 to 23."""

    def is_valid(self) -> Bool:
        """Return True if this names a micronutrient.

        Returns:
            Whether the value is from 0 to 23.
        """
        return 0 <= self.value < MICRONUTRIENTS


comptime FIBER = Micronutrient(0)
comptime CALCIUM = Micronutrient(1)
comptime MAGNESIUM = Micronutrient(2)
comptime PHOSPHORUS = Micronutrient(3)
comptime POTASSIUM = Micronutrient(4)
comptime SODIUM_SALT = Micronutrient(5)
comptime ZINC = Micronutrient(6)
comptime COPPER = Micronutrient(7)
comptime MANGANESE = Micronutrient(8)
comptime SELENIUM = Micronutrient(9)
comptime VITAMIN_C = Micronutrient(10)
comptime THIAMIN = Micronutrient(11)
comptime RIBOFLAVIN = Micronutrient(12)
comptime NIACIN = Micronutrient(13)
comptime PANTOTHENATE = Micronutrient(14)
comptime VITAMIN_B6 = Micronutrient(15)
comptime FOLATE = Micronutrient(16)
comptime CHOLINE = Micronutrient(17)
comptime VITAMIN_B12 = Micronutrient(18)
comptime VITAMIN_A = Micronutrient(19)
comptime VITAMIN_E = Micronutrient(20)
comptime VITAMIN_K = Micronutrient(21)
comptime VITAMIN_D3 = Micronutrient(22)
comptime ESSENTIAL_FATS = Micronutrient(23)


@fieldwise_init
struct Requirement(ImplicitlyCopyable):
    """How much of a micronutrient a man from 31 to 50 needs in a day."""

    var name: String
    """The name."""
    var unit: String
    """The unit of the amounts, `g`, `mg` or `µg`."""
    var least: Float64
    """The allowance or the adequate intake."""
    var most: Float64
    """The upper limit for food, or infinity when there is none."""
    var job: String
    """What it does in a cell."""


def require_micronutrient(micronutrient: Micronutrient) raises:
    """Refuse a value that is not a micronutrient.

    Args:
        micronutrient: The micronutrient.

    Raises:
        Error: If the micronutrient is not valid.
    """
    if not micronutrient.is_valid():
        raise Error("A micronutrient must be one of the 24 micronutrients")


def all_micronutrients() -> List[Micronutrient]:
    """Return every micronutrient.

    Returns:
        The micronutrients in the order of their numbers.
    """
    return [
        FIBER,
        CALCIUM,
        MAGNESIUM,
        PHOSPHORUS,
        POTASSIUM,
        SODIUM_SALT,
        ZINC,
        COPPER,
        MANGANESE,
        SELENIUM,
        VITAMIN_C,
        THIAMIN,
        RIBOFLAVIN,
        NIACIN,
        PANTOTHENATE,
        VITAMIN_B6,
        FOLATE,
        CHOLINE,
        VITAMIN_B12,
        VITAMIN_A,
        VITAMIN_E,
        VITAMIN_K,
        VITAMIN_D3,
        ESSENTIAL_FATS,
    ]


def requirement(micronutrient: Micronutrient) raises -> Requirement:
    """Return how much of a micronutrient the body needs, and why.

    Args:
        micronutrient: The micronutrient.

    Returns:
        The requirement.

    Raises:
        Error: If the micronutrient is not valid.
    """
    require_micronutrient(micronutrient)
    var names: List[String] = [
        "fiber",
        "calcium",
        "magnesium",
        "phosphorus",
        "potassium",
        "sodium",
        "zinc",
        "copper",
        "manganese",
        "selenium",
        "vitamin C",
        "thiamin (B1)",
        "riboflavin (B2)",
        "niacin (B3)",
        "pantothenate (B5)",
        "vitamin B6",
        "folate",
        "choline",
        "vitamin B12",
        "vitamin A",
        "vitamin E",
        "vitamin K",
        "vitamin D",
        "essential fats",
    ]
    var jobs: List[String] = [
        "feeds the microbes of the colon",
        "makes muscle pull and bone hard",
        "holds ATP so that enzymes can use it",
        "builds ATP, DNA and membranes",
        "sets the voltage of each cell",
        "carries the signals of nerves",
        "holds enzymes and DNA switches in shape",
        "passes electrons to oxygen",
        "disarms radicals in mitochondria",
        "sits in the enzymes that remove peroxide",
        "ties collagen fibers together",
        "lets pyruvate from glucose burn",
        "becomes FAD, which carries electrons",
        "becomes NAD, which carries electrons",
        "becomes coenzyme A, which carries fuel",
        "moves nitrogen between amino acids",
        "makes DNA for new cells",
        "builds membranes and a nerve signal",
        "keeps folate at work, and wraps nerves",
        "catches light in the eye",
        "guards membrane fats from oxygen",
        "finishes the proteins that clot blood",
        "lets the gut take in calcium",
        "build membranes, and no cell can make them",
    ]
    var units: List[String] = [
        "g",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "µg",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "mg",
        "µg",
        "mg",
        "µg",
        "µg",
        "mg",
        "µg",
        "µg",
        "g",
    ]
    var least: List[Float64] = [
        38,
        1000,
        420,
        700,
        3400,
        1500,
        11,
        0.9,
        2.3,
        55,
        90,
        1.2,
        1.3,
        16,
        5,
        1.3,
        400,
        550,
        2.4,
        900,
        15,
        120,
        15,
        18.6,
    ]
    # A zero is no limit.
    var most: List[Float64] = [
        0,
        2500,
        0,
        4000,
        0,
        2300,
        40,
        10,
        11,
        400,
        2000,
        0,
        0,
        0,
        0,
        100,
        0,
        3500,
        0,
        0,
        0,
        0,
        100,
        0,
    ]
    var i = micronutrient.value
    return Requirement(
        names[i],
        units[i],
        least[i],
        most[i] if most[i] > 0 else inf[DType.float64](),
        jobs[i],
    )


def food_content(food: Food, micronutrient: Micronutrient) raises -> Float64:
    """Return how much of a micronutrient 100 g of a food holds.

    The database leaves the choline, the vitamin E and the vitamin K of wild
    Atlantic salmon empty. The values here are those of cooked sockeye. The
    pantothenate of a frankfurter is empty too, and it is 0 here.

    Args:
        food: The food.
        micronutrient: The micronutrient.

    Returns:
        The amount, in the unit of `requirement`.

    Raises:
        Error: If the food or the micronutrient is not valid.
    """
    require_known_food(food)
    require_micronutrient(micronutrient)
    # One row for each food, in the order of the micronutrients.
    # It is one flat array, because a list of lists is slow to build.
    var table: Array[Float64, FOODS * MICRONUTRIENTS] = [
        2.2,
        99,
        79,
        49,
        558,
        79,
        0.53,
        0.13,
        0.897,
        1,
        28.1,
        0.078,
        0.189,
        0.724,
        0.065,
        0.195,
        194,
        19.3,
        0,
        469,
        2.03,
        482.9,
        0,
        0.165,
        2.6,
        47,
        21,
        66,
        316,
        33,
        0.41,
        0.049,
        0.21,
        2.5,
        89.2,
        0.071,
        0.117,
        0.639,
        0.573,
        0.175,
        63,
        18.7,
        0,
        31,
        0.78,
        101.6,
        0,
        0.038,
        2.4,
        6,
        5,
        11,
        107,
        1,
        0.04,
        0.027,
        0.035,
        0,
        4.6,
        0.017,
        0.026,
        0.091,
        0.061,
        0.041,
        3,
        3.4,
        0,
        3,
        0.18,
        2.2,
        0,
        0.051,
        7.9,
        19,
        36,
        180,
        369,
        2,
        1.27,
        0.251,
        0.494,
        2.8,
        1.5,
        0.169,
        0.073,
        1.06,
        0.638,
        0.178,
        181,
        32.7,
        0,
        0,
        0.11,
        1.7,
        0,
        0.175,
        6,
        161,
        75,
        212,
        254,
        455,
        1.77,
        0.227,
        2.174,
        25.7,
        0,
        0.394,
        0.167,
        4.438,
        0.646,
        0.215,
        42,
        27.2,
        0,
        0,
        2.66,
        7.8,
        0,
        1.592,
        0,
        15,
        37,
        256,
        628,
        56,
        0.82,
        0.321,
        0.021,
        46.8,
        0,
        0.275,
        0.487,
        10.077,
        1.92,
        0.944,
        29,
        112.6,
        3.05,
        13,
        0.99,
        0.1,
        9.4,
        3.256,
        6.7,
        98,
        158,
        346,
        441,
        2,
        3.09,
        1.586,
        3.414,
        4.9,
        1.3,
        0.341,
        0.15,
        1.125,
        0.57,
        0.537,
        98,
        39.2,
        0,
        1,
        0.7,
        2.7,
        0,
        47.174,
        0,
        113,
        10,
        84,
        132,
        43,
        0.37,
        0.025,
        0.004,
        3.7,
        0,
        0.046,
        0.169,
        0.089,
        0.373,
        0.036,
        5,
        14.3,
        0.45,
        46,
        0.07,
        0.3,
        1.3,
        0.195,
        0,
        15,
        29,
        228,
        256,
        74,
        1,
        0.049,
        0.017,
        27.6,
        0,
        0.07,
        0.114,
        13.712,
        0.965,
        0.6,
        4,
        85.3,
        0.34,
        6,
        0.27,
        0.3,
        0.1,
        0.77,
        0,
        56,
        12,
        198,
        138,
        142,
        1.29,
        0.072,
        0.028,
        30.7,
        0,
        0.04,
        0.457,
        0.075,
        1.533,
        0.17,
        47,
        293.8,
        0.89,
        160,
        1.05,
        0.3,
        2,
        1.911,
        0,
        1,
        0,
        0,
        1,
        2,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0.3,
        0,
        0,
        14.35,
        60.2,
        0,
        10.523,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        2.7,
        144,
        23,
        98,
        126,
        490,
        0.74,
        0.101,
        0.536,
        22,
        0,
        0.533,
        0.243,
        4.78,
        0.536,
        0.087,
        171,
        14.6,
        0,
        0,
        0.22,
        0.2,
        0,
        1.602,
        0,
        24,
        20,
        194,
        304,
        75,
        6.25,
        0.08,
        0.011,
        21.5,
        0,
        0.047,
        0.176,
        5.098,
        0.658,
        0.366,
        10,
        80.8,
        2.73,
        3,
        0.12,
        1.6,
        0,
        0.517,
        0,
        12,
        9,
        152,
        316,
        992,
        2.03,
        0.055,
        0.021,
        10.3,
        0,
        0.018,
        0.043,
        2.028,
        0,
        0.185,
        10,
        48.6,
        1.38,
        0,
        0.2,
        1.8,
        0.9,
        0.765,
        0,
        1,
        0,
        9,
        5,
        3,
        0.09,
        0.007,
        0.003,
        0.1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0.3,
        0,
        0,
        0,
        0,
        0,
        0,
    ]
    return table[food.value * MICRONUTRIENTS + micronutrient.value]
