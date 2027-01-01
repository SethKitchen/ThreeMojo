# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Diets, life tables and the years of life of a diet change.

The expected gains are Table 1, S2 Table and S3 Table of Fadnes and others,
PLOS Medicine 19(2), 2022, e1003889. They have one decimal and the life
table of 2019, and this port has that of 2024, so they agree to 0.2 years.
"""

from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.imaging.transfer import Rgba
from extensions.nutrition.foods import (
    ADDED_OILS,
    DAIRY,
    Diet,
    EGGS,
    FISH,
    FOOD_GROUPS,
    FRUITS,
    FoodGroup,
    FoodHazard,
    GRAM64,
    KILOJOULE64,
    LEGUMES,
    NUTS,
    PROCESSED_MEAT,
    RED_MEAT,
    REFINED_GRAINS,
    SWEET_DRINKS,
    VEGETABLES,
    WHITE_MEAT,
    WHOLE_GRAINS,
    evidence_score,
    feasible_diet,
    food_hazard,
    food_name,
    intake_limit,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import (
    CLOSED_END,
    LifeTable,
    OPEN_END,
    TableEnd,
    effect_at,
    us_life_table,
)
from extensions.nutrition.longevity import (
    ChangeModel,
    HazardChange,
    LifeGain,
    adjusted_ratio,
    change_interval,
    diet_hazard,
    food_gains,
    food_ratio,
    gain_image,
    gain_interval,
    years_gained,
)
from render.framebuffer import Color, Framebuffer
from std.math import exp, inf, log, nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Duration64, Mass64, YEAR64

comptime INF = inf[DType.float64]()


def _years(value: Float64) -> Duration64:
    return Duration64(value, YEAR64)


def _grams(value: Float64) -> Mass64:
    return Mass64(value, GRAM64)


def _pixel(image: Framebuffer, x: Int, y: Int) -> Color:
    var at = (y * image.width + x) * 4
    return Color(image.pixels[at], image.pixels[at + 1], image.pixels[at + 2])


def test_diets_have_the_published_energy() raises:
    assert_almost_equal(
        typical_western_diet().energy().to(KILOJOULE64), 8085, atol=1e-9
    )
    assert_almost_equal(
        feasible_diet().energy().to(KILOJOULE64), 7850, atol=1e-9
    )
    assert_almost_equal(
        optimal_diet().energy().to(KILOJOULE64), 7615, atol=1e-9
    )


def test_hazards() raises:
    # A table entry, a point between two, and one across a gap.
    assert_almost_equal(food_hazard(NUTS, _grams(25)).ratio, 0.84, atol=1e-14)
    assert_almost_equal(
        food_hazard(WHOLE_GRAINS, _grams(225)).ratio, 0.71, atol=1e-14
    )
    assert_almost_equal(
        food_hazard(LEGUMES, _grams(50)).ratio, 0.95, atol=1e-14
    )
    assert_almost_equal(
        food_hazard(LEGUMES, _grams(50)).spread, 0.03, atol=1e-14
    )
    # No food, and the last intake.
    for k in range(FOOD_GROUPS):
        var group = FoodGroup(k)
        assert_equal(food_hazard(group, _grams(0)).ratio, 1)
        assert_equal(food_hazard(group, _grams(0)).spread, 0)
        _ = food_hazard(group, intake_limit(group))
        assert_true(food_name(group).byte_length() > 0)
    assert_equal(food_hazard(EGGS, intake_limit(EGGS)).ratio, 1.5)
    assert_equal(intake_limit(ADDED_OILS).to(GRAM64), 100)
    assert_equal(evidence_score(WHOLE_GRAINS), 8)
    assert_equal(evidence_score(SWEET_DRINKS), 5.5)
    with assert_raises(contains="no score"):
        _ = evidence_score(ADDED_OILS)
    with assert_raises(contains="14 groups"):
        _ = food_name(FoodGroup(14))
    with assert_raises(contains="14 groups"):
        _ = food_hazard(FoodGroup(-1), _grams(0))
    with assert_raises(contains="150.0 g a day of nuts"):
        _ = food_hazard(NUTS, _grams(151))
    with assert_raises(contains="An intake must be"):
        _ = food_hazard(NUTS, _grams(-1))


def test_life_tables() raises:
    # The life expectancies that the report prints, to 0.1 year.
    var men = us_life_table(MALE)
    var women = us_life_table(FEMALE)
    var ages: List[Int] = [20, 40, 60, 80]
    var male: List[Float64] = [57.4, 39.0, 22.1, 8.6]
    var female: List[Float64] = [62.1, 42.9, 24.9, 9.9]
    for k in range(4):
        assert_almost_equal(
            men.expectancy(ages[k], OPEN_END).to(YEAR64), male[k], atol=0.06
        )
        assert_almost_equal(
            women.expectancy(ages[k], OPEN_END).to(YEAR64),
            female[k],
            atol=0.06,
        )
    assert_almost_equal(men.expectancy(0, OPEN_END).to(YEAR64), 76.5, atol=0.06)
    assert_almost_equal(
        women.expectancy(0, OPEN_END).to(YEAR64), 81.4, atol=0.06
    )
    with assert_raises(contains="valid sex"):
        _ = us_life_table(Sex(2))
    # A constant hazard h has the expectancy 1 / h, and a ratio divides it.
    var h = 0.05
    var flat = LifeTable(
        List[Float64](length=40, fill=1.0 - exp(-h)), _years(20)
    )
    assert_almost_equal(flat.hazard(3), h, rtol=1e-13)
    assert_almost_equal(flat.expectancy(5, OPEN_END).to(YEAR64), 20, rtol=1e-12)
    assert_almost_equal(
        flat.changed_expectancy(5, 0.5, _years(0), OPEN_END).to(YEAR64),
        40,
        rtol=1e-12,
    )
    assert_almost_equal(
        flat.expectancy(5, CLOSED_END).to(YEAR64),
        20 * (1.0 - exp(-35 * h)),
        rtol=1e-12,
    )
    assert_almost_equal(effect_at(0.5, 2, 10), 0.9, rtol=1e-15)
    assert_equal(effect_at(0.5, 10, 10), 0.5)


def test_life_table_refusals() raises:
    with assert_raises(contains="needs a year"):
        _ = LifeTable(List[Float64](), _years(1))
    with assert_raises(contains="between 0 and 1"):
        _ = LifeTable([0.0], _years(1))
    with assert_raises(contains="between 0 and 1"):
        _ = LifeTable([1.0], _years(1))
    with assert_raises(contains="must be positive"):
        _ = LifeTable([0.5], _years(0))
    with assert_raises(contains="must be positive"):
        _ = LifeTable([0.5], _years(INF))
    var table = LifeTable([0.5], _years(1))
    with assert_raises(contains="no such age"):
        _ = table.hazard(1)
    with assert_raises(contains="no such age"):
        _ = table.expectancy(-1, OPEN_END)
    with assert_raises(contains="open or closed"):
        _ = table.expectancy(0, TableEnd(2))
    for ratio in [0.0, INF]:
        with assert_raises(contains="hazard ratio"):
            _ = table.changed_expectancy(0, ratio, _years(1), OPEN_END)
    for delay in [-1.0, INF]:
        with assert_raises(contains="A delay"):
            _ = table.changed_expectancy(0, 1.0, _years(delay), OPEN_END)


def test_gains_match_the_paper() raises:
    var typical = typical_western_diet()
    var ages: List[Int] = [20, 40, 60, 80]
    var tables = [us_life_table(FEMALE), us_life_table(MALE)]
    # Table 1, for women and then men.
    var feasible: List[List[Float64]] = [
        [6.2, 5.7, 4.5, 2.0],
        [7.3, 6.5, 4.8, 1.9],
    ]
    var best: List[List[Float64]] = [
        [10.7, 10.0, 8.0, 3.4],
        [13.0, 11.7, 8.8, 3.4],
    ]
    # S3 Table: the change of the gain when the full effect takes 30 years.
    var slower: List[List[Float64]] = [
        [-0.4, -1.2, -2.8, -2.4],
        [-0.9, -1.8, -3.6, -2.4],
    ]
    for s in range(2):
        for k in range(4):
            var half = years_gained(
                tables[s], ages[k], typical, feasible_diet(), ChangeModel()
            ).to(YEAR64)
            var full = years_gained(
                tables[s], ages[k], typical, optimal_diet(), ChangeModel()
            ).to(YEAR64)
            var slow = years_gained(
                tables[s],
                ages[k],
                typical,
                optimal_diet(),
                ChangeModel(delay=_years(30)),
            ).to(YEAR64)
            assert_almost_equal(half, feasible[s][k], atol=0.25)
            assert_almost_equal(full, best[s][k], atol=0.25)
            assert_almost_equal(slow - full, slower[s][k], atol=0.35)
    # An open table gives a much larger total.
    var open = years_gained(
        tables[0], 20, typical, optimal_diet(), ChangeModel(end=OPEN_END)
    )
    assert_true(open.to(YEAR64) > 13.5)


def test_food_gains_match_the_paper() raises:
    # S2 Table: the gain of a woman of 20 on the optimal diet, with its 95
    # percent interval.
    var groups: List[FoodGroup] = [
        LEGUMES,
        WHOLE_GRAINS,
        NUTS,
        FISH,
        FRUITS,
        VEGETABLES,
        DAIRY,
        EGGS,
        REFINED_GRAINS,
        SWEET_DRINKS,
        RED_MEAT,
        PROCESSED_MEAT,
        WHITE_MEAT,
    ]
    var gain: List[Float64] = [
        2.2,
        2.0,
        1.7,
        0.5,
        0.4,
        0.3,
        0.1,
        0.7,
        0.9,
        1.1,
        1.6,
        1.6,
        0.0,
    ]
    var low: List[Float64] = [
        1.2,
        1.4,
        1.5,
        -0.2,
        -0.1,
        -0.6,
        -0.2,
        -0.2,
        -0.3,
        0.3,
        1.5,
        1.5,
        -2.0,
    ]
    var high: List[Float64] = [
        3.5,
        2.7,
        2.0,
        1.3,
        0.9,
        1.4,
        0.4,
        1.7,
        2.2,
        1.8,
        1.8,
        1.8,
        1.7,
    ]
    var gains = food_gains(
        us_life_table(FEMALE),
        20,
        typical_western_diet(),
        optimal_diet(),
        ChangeModel(),
        400,
        7,
    )
    assert_equal(len(gains), FOOD_GROUPS)
    assert_true(gains[0].group == LEGUMES)
    for k in range(1, len(gains)):
        assert_true(gains[k].life.gain <= gains[k - 1].life.gain)
    for k in range(len(groups)):
        for food in gains:
            if food.group == groups[k]:
                assert_almost_equal(
                    food.life.gain.to(YEAR64), gain[k], atol=0.15
                )
                assert_almost_equal(food.life.low.to(YEAR64), low[k], atol=0.4)
                assert_almost_equal(
                    food.life.high.to(YEAR64), high[k], atol=0.4
                )
    # Oil does not change, so it has no gain and no uncertainty.
    for food in gains:
        if food.group == ADDED_OILS:
            assert_equal(food.life.gain.value, 0)
            assert_equal(food.life.low.value, 0)
            assert_equal(food.life.high.value, 0)


def test_whole_interval_and_strength() raises:
    var table = us_life_table(MALE)
    var typical = typical_western_diet()
    var life = gain_interval(
        table, 20, typical, optimal_diet(), ChangeModel(), 200, 3
    )
    # The paper gives 9.4 to 14.3 for men of 20.
    assert_almost_equal(life.low.to(YEAR64), 9.4, atol=1.2)
    assert_almost_equal(life.high.to(YEAR64), 14.3, atol=1.2)
    assert_true(life.low < life.gain and life.gain < life.high)
    # The strength scales the change of a ratio, on both sides of 1.
    assert_almost_equal(adjusted_ratio(0.8, 0.5), 0.9, rtol=1e-15)
    assert_almost_equal(adjusted_ratio(0.8, 1.5), 0.7, rtol=1e-15)
    assert_almost_equal(adjusted_ratio(1.25, 0.5), 1.0 / 0.9, rtol=1e-15)
    assert_almost_equal(adjusted_ratio(1.25, 1.0), 1.25, rtol=1e-15)
    assert_equal(diet_hazard(typical, optimal_diet(), 0.0), 1)
    # The change back is the reciprocal.
    assert_almost_equal(
        diet_hazard(typical, optimal_diet())
        * diet_hazard(optimal_diet(), typical),
        1,
        rtol=1e-14,
    )
    assert_almost_equal(
        food_ratio(RED_MEAT, typical, optimal_diet(), 1.0),
        1.0 / 1.18,
        rtol=1e-14,
    )


def test_longevity_refusals() raises:
    var table = us_life_table(MALE)
    var typical = typical_western_diet()
    for strength in [-0.1, 1.6]:
        with assert_raises(contains="strength"):
            _ = ChangeModel(strength=strength)
    with assert_raises(contains="open or closed"):
        _ = ChangeModel(end=TableEnd(-1))
    for draws in [1, 100001]:
        with assert_raises(contains="draws"):
            _ = gain_interval(
                table, 20, typical, typical, ChangeModel(), draws, 1
            )
    assert_almost_equal(
        typical.with_intake(NUTS, _grams(30)).intake(NUTS).to(GRAM64),
        30,
        rtol=1e-14,
    )
    with assert_raises(contains="14 groups"):
        _ = typical.intake(FoodGroup(14))
    with assert_raises(contains="An intake must be"):
        _ = typical.with_intake(NUTS, _grams(nan[DType.float64]()))


def test_change_interval() raises:
    var table = us_life_table(MALE)
    var model = ChangeModel()
    # No change has no gain and no uncertainty.
    var none = change_interval(table, 40, [], model, 5, 1)
    assert_equal(none.gain.value, 0)
    assert_equal(none.low.value, 0)
    assert_equal(none.high.value, 0)
    # A change of a hazard that has no spread is exact.
    var sure = HazardChange(FoodHazard(1, 0), FoodHazard(0.8, 0))
    var one = change_interval(table, 40, [sure], model, 5, 1)
    assert_almost_equal(
        one.gain.value,
        (
            table.changed_expectancy(40, 0.8, model.delay, model.end)
            - table.expectancy(40, model.end)
        ).value,
        rtol=1e-12,
    )
    assert_equal(one.low.value, one.gain.value)
    assert_equal(one.high.value, one.gain.value)
    # Two of them multiply.
    var two = change_interval(table, 40, [sure, sure], model, 5, 1)
    assert_almost_equal(
        two.gain.value,
        (
            table.changed_expectancy(40, 0.64, model.delay, model.end)
            - table.expectancy(40, model.end)
        ).value,
        rtol=1e-12,
    )
    for bad in [FoodHazard(0.5, 0.5), FoodHazard(1, -0.1)]:
        with assert_raises(contains="larger than its spread"):
            _ = change_interval(
                table, 40, [HazardChange(bad, sure.after)], model, 5, 1
            )
        with assert_raises(contains="larger than its spread"):
            _ = change_interval(
                table, 40, [HazardChange(sure.before, bad)], model, 5, 1
            )


def test_gain_image() raises:
    var red = Rgba(1, 0, 0, 1)
    var gains: List[LifeGain] = [
        LifeGain(_years(4), _years(2), _years(6)),
        LifeGain(_years(-1), _years(-9), _years(0.5)),
    ]
    var image = gain_image(gains, [red, red], _years(-2), _years(8), 101, 100)
    # The first bar runs from 0 at column 20 to 4 years at column 60.
    assert_equal(_pixel(image, 40, 15).r, 255)
    assert_equal(_pixel(image, 40, 15).g, 0)
    assert_equal(_pixel(image, 65, 15).g, 255)
    # The second bar is left of 0, and its interval is cut at the edge.
    assert_equal(_pixel(image, 15, 65).g, 0)
    assert_true(_pixel(image, 0, 75).r < 100)
    for width in [63, 4097]:
        with assert_raises(contains="4096 pixels"):
            _ = gain_image(gains, [red, red], _years(-2), _years(8), width, 100)
        with assert_raises(contains="4096 pixels"):
            _ = gain_image(gains, [red, red], _years(-2), _years(8), 100, width)
    with assert_raises(contains="32 gains"):
        _ = gain_image(gains, [red], _years(-2), _years(8), 100, 100)
    with assert_raises(contains="32 gains"):
        _ = gain_image(
            List[LifeGain](), List[Rgba](), _years(-2), _years(8), 100, 100
        )
    with assert_raises(contains="32 gains"):
        _ = gain_image(
            List[LifeGain](length=33, fill=gains[0]),
            List[Rgba](length=33, fill=red),
            _years(-2),
            _years(8),
            100,
            100,
        )
    for ends in [(1.0, 8.0), (-2.0, 0.0), (-2.0, 99.0)]:
        with assert_raises(contains="must hold 0"):
            _ = gain_image(
                gains, [red, red], _years(ends[0]), _years(ends[1]), 100, 100
            )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
