# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The years of life of a change of diet at age 20, food by food.

    mojo run --num-threads 1 -I . examples/longevity.mojo [out/longevity.png]

The page is Nutrition and longevity. Men and women of 20 in the United
States change a typical Western diet to the optimal diet of the
Food4HealthyLife study for life. Each pair of bars is one food group, from
the largest gain at the top: blue for men, orange for women. The dark lines
are the 95 percent uncertainty intervals. A gray line marks each year.

The program prints the gain of each food group and of the whole change, and
the gains of a change at 20, 40, 60 and 80.
"""

from extensions.humanoid.sex import FEMALE, MALE
from extensions.imaging.transfer import Rgba
from extensions.nutrition.foods import (
    FoodGroup,
    feasible_diet,
    food_name,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import (
    ChangeModel,
    FoodGain,
    LifeGain,
    food_gains,
    gain_image,
    gain_interval,
    years_gained,
)
from render.png import encode
from std.pathlib import Path
from tools._example_output import example_destination
from units.si import Duration64, YEAR64

comptime DEFAULT_OUTPUT = "out/longevity.png"
comptime DRAWS = 400
comptime SEED = 0x9E3779B97F4A7C15


def _of(gains: List[FoodGain], group: FoodGroup) raises -> LifeGain:
    """Return the gain of one food group."""
    for food in gains:
        if food.group == group:
            return food.life
    raise Error("There is no gain of ", food_name(group))


def _show(name: String, life: LifeGain):
    """Print a gain with its interval, in years."""
    print(
        name,
        round(life.gain.to(YEAR64), 1),
        "(",
        round(life.low.to(YEAR64), 1),
        "to",
        round(life.high.to(YEAR64), 1),
        ")",
    )


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var before = typical_western_diet()
    var after = optimal_diet()
    var model = ChangeModel()
    var men = us_life_table(MALE)
    var women = us_life_table(FEMALE)
    var men_gains = food_gains(men, 20, before, after, model, DRAWS, SEED)
    var women_gains = food_gains(women, 20, before, after, model, DRAWS, SEED)
    var bars = List[LifeGain]()
    var colors = List[Rgba]()
    for food in men_gains:
        if after.intake(food.group) == before.intake(food.group):
            continue
        var other = _of(women_gains, food.group)
        bars.append(food.life)
        bars.append(other)
        colors.append(Rgba(0.16, 0.42, 0.78, 1))
        colors.append(Rgba(0.92, 0.55, 0.16, 1))
        _show(String("Men, ", food_name(food.group), ":"), food.life)
        _show(String("Women, ", food_name(food.group), ":"), other)
    var image = gain_image(
        bars, colors, Duration64(-3, YEAR64), Duration64(5, YEAR64), 720, 520
    )
    Path(destination).write_bytes(encode(image))
    _show(
        "Men, the whole change:",
        gain_interval(men, 20, before, after, model, DRAWS, SEED),
    )
    _show(
        "Women, the whole change:",
        gain_interval(women, 20, before, after, model, DRAWS, SEED),
    )
    for age in [20, 40, 60, 80]:
        print(
            "At",
            age,
            ": halfway",
            round(
                years_gained(men, age, before, feasible_diet(), model).to(
                    YEAR64
                ),
                1,
            ),
            "for men and",
            round(
                years_gained(women, age, before, feasible_diet(), model).to(
                    YEAR64
                ),
                1,
            ),
            "for women; all of it",
            round(years_gained(men, age, before, after, model).to(YEAR64), 1),
            "and",
            round(years_gained(women, age, before, after, model).to(YEAR64), 1),
        )
    print("Wrote", destination)
