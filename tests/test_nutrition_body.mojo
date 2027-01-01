# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Virtual populations, body weight and meals.

`assets/nutrition/nutrition_expected.txt` holds the body weight and the meal
of scipy 1.18.1. See `assets/nutrition/make_nutrition.py`.
"""

from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.body_weight import (
    Adult,
    EnergyRate64,
    KILOCALORIE_PER_DAY,
    WeightHistory,
    balance_energy,
    fat_mass,
    resting_energy,
    simulate_weight,
    tissue_energy,
)
from extensions.nutrition.foods import (
    Diet,
    GRAM64,
    KILOGRAM64,
    NUTS,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import CLOSED_END, us_life_table
from extensions.nutrition.longevity import (
    ChangeModel,
    diet_hazard,
    years_gained,
)
from extensions.nutrition.meal import (
    MealGut,
    MealHistory,
    average_adult_gut,
    simulate_meal,
)
from extensions.nutrition.population import (
    impact_fraction,
    simulate_change,
    virtual_population,
)
from std.math import inf, nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import (
    DAY64,
    Duration64,
    Frequency64,
    Length64,
    MINUTE64,
    Mass64,
    PER_MINUTE64,
    YEAR64,
)

comptime INF = inf[DType.float64]()
comptime NAN = nan[DType.float64]()


def _expected(name: String) raises -> List[Float64]:
    var text = open("assets/nutrition/nutrition_expected.txt", "r").read()
    var out = List[Float64]()
    for line in text.splitlines():
        if not String(line).startswith(name + " "):
            continue
        var parts = line.split(" ")
        for k in range(1, len(parts)):
            out.append(atof(String(parts[k])))
    return out^


def _adult(
    sex: Sex = MALE,
    age: Float64 = 40,
    height: Float64 = 1.8,
    weight: Float64 = 90,
    activity: Float64 = 1.6,
) raises -> Adult:
    return Adult(
        sex,
        Duration64(age, YEAR64),
        Length64(height),
        Mass64(weight, KILOGRAM64),
        activity,
    )


def _follow(
    person: Adult,
    change: Float64 = 0,
    first: Float64 = 0.5,
    second: Float64 = 0.5,
    sodium: Float64 = 0,
    step: Float64 = 1,
    end: Float64 = 10,
) raises -> WeightHistory:
    return simulate_weight(
        person,
        EnergyRate64(change, KILOCALORIE_PER_DAY),
        first,
        second,
        Mass64(sodium, GRAM64),
        Duration64(step, DAY64),
        Duration64(end, DAY64),
    )


def test_weight_against_scipy() raises:
    var expected = _expected("weight")
    var man = _follow(_adult(), -500, 0.5, 0.4, -0.5, 0.05, 1095)
    var woman = _follow(
        _adult(FEMALE, 30, 1.65, 65, 1.5), 200, 0.5, 0.5, 0, 0.05, 1095
    )
    var days: List[Int] = [30, 365, 1095]
    for d in range(3):
        var k = days[d] * 20
        assert_almost_equal(man.fat[k], expected[4 * d], rtol=1e-7)
        assert_almost_equal(man.lean[k], expected[4 * d + 1], rtol=1e-7)
        assert_almost_equal(man.glycogen[k], expected[4 * d + 2], rtol=1e-7)
        assert_almost_equal(man.fluid[k], expected[4 * d + 3], rtol=1e-7)
        assert_almost_equal(woman.fat[k], expected[12 + 4 * d], rtol=1e-7)
        assert_almost_equal(woman.lean[k], expected[13 + 4 * d], rtol=1e-7)
    assert_almost_equal(man.weight(0).to(KILOGRAM64), 90, rtol=1e-13)
    assert_true(man.weight(21900) < man.weight(7300))


def test_weight_rules() raises:
    var person = _adult()
    # Mifflin and St Jeor by hand: 9.99 90 + 625 1.8 - 4.92 40 + 5.
    assert_almost_equal(
        resting_energy(person).to(KILOCALORIE_PER_DAY), 1832.3, rtol=1e-13
    )
    assert_almost_equal(
        balance_energy(person).to(KILOCALORIE_PER_DAY), 2931.68, rtol=1e-13
    )
    # The rule of thumb of Hall and others: a lasting change of 100 kJ a day
    # changes the weight by about 1 kg in the end, and half of it in about 1
    # year.
    var long = _follow(person, -23.9 * 5, step=1, end=9000)
    var year = 90 - long.weight(365).to(KILOGRAM64)
    var last = 90 - long.weight(9000).to(KILOGRAM64)
    assert_true(4 < last < 7)
    assert_true(0.4 < year / last < 0.65)
    # With no change, nothing moves.
    var still = _follow(person, end=0.2)
    assert_equal(len(still.times), 2)
    assert_almost_equal(still.weight(1).to(KILOGRAM64), 90, rtol=1e-13)


def test_weight_refusals() raises:
    with assert_raises(contains="valid sex"):
        _ = _adult(sex=Sex(2))
    for age in [17.0, 101.0]:
        with assert_raises(contains="age"):
            _ = _adult(age=age)
    for height in [1.1, 2.6]:
        with assert_raises(contains="height"):
            _ = _adult(height=height)
    for weight in [29.0, 401.0]:
        with assert_raises(contains="weight"):
            _ = _adult(weight=weight)
    for activity in [1.1, 2.7]:
        with assert_raises(contains="activity"):
            _ = _adult(activity=activity)
    var person = _adult()
    for share in [0.0, 1.1]:
        with assert_raises(contains="first carbohydrate"):
            _ = _follow(person, first=share)
    for share in [-0.1, 1.1]:
        with assert_raises(contains="new carbohydrate"):
            _ = _follow(person, second=share)
    with assert_raises(contains="sodium"):
        _ = _follow(person, sodium=101)
    with assert_raises(contains="must be finite"):
        _ = _follow(person, change=INF)
    with assert_raises(contains="below 0"):
        _ = _follow(person, change=-9000)
    for step in [0.0, 1.5]:
        with assert_raises(contains="A step"):
            _ = _follow(person, step=step)
    for end in [0.0, 100001.0]:
        with assert_raises(contains="100000 steps"):
            _ = _follow(person, end=end)
    with assert_raises(contains="no fat"):
        _ = _follow(_adult(age=18, height=2.5, weight=60))
    for index in [-1, 11]:
        with assert_raises(contains="no such record"):
            _ = _follow(person).weight(index)


def _minutes(value: Float64) -> Duration64:
    return Duration64(value, MINUTE64)


def _eat(
    glucose: Float64 = 75,
    eating: Float64 = 10,
    step: Float64 = 1,
    end: Float64 = 60,
) raises -> MealHistory:
    return simulate_meal(
        average_adult_gut(),
        Mass64(glucose, GRAM64),
        _minutes(eating),
        _minutes(step),
        _minutes(end),
    )


def test_tissue_energy() raises:
    # At a fat mass of 10.4 kg, half of a change is fat.
    var half = tissue_energy(Mass64(10.4)).value
    assert_almost_equal(half, 0.5e6 * (39.5 + 0.75 + 7.6 + 0.96), rtol=1e-9)
    # More fat brings the energy closer to that of fat alone.
    assert_true(half < tissue_energy(Mass64(40)).value < 40.25e6)
    for bad in [0.0, inf[DType.float64]()]:
        with assert_raises(contains="A fat mass"):
            _ = tissue_energy(Mass64(bad))
    # On the 60th day of a diet, the fat and the lean tissue that the model
    # takes away hold this energy.
    var man = Adult(
        MALE, Duration64(40, YEAR64), Length64(1.8), Mass64(90), 1.5
    )
    var fat = fat_mass(man)
    var body = simulate_weight(
        man,
        EnergyRate64(-500, KILOCALORIE_PER_DAY),
        0.5,
        0.5,
        Mass64(0),
        Duration64(1, DAY64),
        Duration64(60, DAY64),
    )
    assert_almost_equal(body.fat[0], fat.value, rtol=1e-12)
    var lost_fat = body.fat[59] - body.fat[60]
    var lost = lost_fat + body.lean[59] - body.lean[60]
    assert_almost_equal(
        (40.25e6 * lost_fat + 8.56e6 * (lost - lost_fat)) / lost,
        tissue_energy(Mass64(body.fat[60])).value,
        rtol=1e-3,
    )


def test_meal_against_scipy() raises:
    var expected = _expected("meal")
    var meal = _eat(step=0.1, end=300)
    var times: List[Int] = [30, 60, 120, 300]
    for t in range(4):
        var k = times[t] * 10
        assert_almost_equal(meal.stomach[k], expected[3 * t], rtol=1e-6)
        assert_almost_equal(meal.intestine[k], expected[3 * t + 1], rtol=1e-6)
        assert_almost_equal(meal.absorbed[k], expected[3 * t + 2], rtol=1e-6)
    # All the glucose is in one of the three places or was not absorbed.
    var last = len(meal.times) - 1
    assert_almost_equal(
        meal.stomach[last] + meal.intestine[last] + meal.absorbed[last] / 0.9,
        75,
        rtol=1e-12,
    )
    var peak = meal.peak()
    assert_true(10 < peak[0].to(MINUTE64) < 60)
    assert_almost_equal(
        peak[1], meal.appearance[Int(peak[0].to(MINUTE64) * 10 + 0.5)]
    )


def test_meal_refusals() raises:
    with assert_raises(contains="no peak"):
        _ = MealHistory().peak()
    for glucose in [0.0, 1001.0]:
        with assert_raises(contains="glucose of a meal"):
            _ = _eat(glucose=glucose)
    for step in [0.0, 6.0]:
        with assert_raises(contains="5 minutes"):
            _ = _eat(step=step)
    for end in [0.0, 100001.0]:
        with assert_raises(contains="100000 steps"):
            _ = _eat(end=end)
    for eating in [0.5, 61.0]:
        with assert_raises(contains="eating time"):
            _ = _eat(eating=eating)

    def gut(
        fast: Float64, slow: Float64, take: Float64, shares: List[Float64]
    ) raises {}:
        _ = MealGut(
            Frequency64(fast, PER_MINUTE64),
            Frequency64(slow, PER_MINUTE64),
            Frequency64(take, PER_MINUTE64),
            shares[0],
            shares[1],
            shares[2],
        )

    var good: List[Float64] = [0.8, 0.2, 0.9]
    for slow in [0.0, 0.2]:
        with assert_raises(contains="out of order"):
            gut(0.1, slow, 0.1, good)
    for take in [0.0, INF]:
        with assert_raises(contains="positive and finite"):
            gut(0.1, 0.01, take, good)
    var wrong: List[List[Float64]] = [
        [0.8, 0.0, 0.9],
        [0.2, 0.8, 0.9],
        [1.0, 0.2, 0.9],
    ]
    for shares in wrong:
        with assert_raises(contains="must rise"):
            gut(0.1, 0.01, 0.1, shares)
    for share in [0.0, 1.1]:
        with assert_raises(contains="absorbed share"):
            gut(0.1, 0.01, 0.1, [0.8, 0.2, share])


def test_population() raises:
    var typical = typical_western_diet()
    var before = virtual_population(typical, 0.3, 4000, 11)
    var mean = 0.0
    for diet in before:
        mean += diet.grams[0] / 4000
    # The standard error of the mean is 50 0.3 / sqrt(4000) = 0.24.
    assert_almost_equal(mean, 50, atol=0.8)
    # With no variation, each person has the mean diet, and the population
    # avoids the deaths of the hazard ratio.
    var same = virtual_population(typical, 0, 3, 1)
    var better = List[Diet](length=3, fill=optimal_diet())
    assert_almost_equal(same[2].grams[1], 250, rtol=1e-14)
    assert_almost_equal(
        impact_fraction(same, better),
        1.0 - diet_hazard(typical, optimal_diet()),
        rtol=1e-13,
    )
    assert_true(impact_fraction(better, same) < 0)
    # A very spread intake stays within the hazards.
    for diet in virtual_population(optimal_diet(), 2, 200, 5):
        assert_true(diet.grams[NUTS.value] <= 150)


def test_simulated_change() raises:
    # A population with one diet has the gain of the life table. The
    # standard deviation of a gain is below 8 years, so the standard error
    # over 4000 people is below 0.13.
    var table = us_life_table(MALE)
    var typical = typical_western_diet()
    var people = 4000
    var before = List[Diet](length=people, fill=typical)
    var after = List[Diet](length=people, fill=optimal_diet())
    var result = simulate_change(table, 40, before, after, ChangeModel(), 9)
    assert_almost_equal(
        result.gain.to(YEAR64),
        years_gained(table, 40, typical, optimal_diet(), ChangeModel()).to(
            YEAR64
        ),
        atol=0.3,
    )
    assert_equal(len(result.alive_before), 61)
    assert_equal(result.alive_before[0], people)
    assert_equal(result.alive_after[0], people)
    # The report has 52469 of 95339 men of 40 alive at 80.
    assert_almost_equal(
        Float64(result.alive_before[40]) / Float64(people),
        52469.0 / 95339.0,
        atol=0.025,
    )
    for k in range(1, 61):
        assert_true(result.alive_after[k] >= result.alive_before[k])
        assert_true(result.alive_after[k] <= result.alive_after[k - 1])
    assert_true(result.alive_after[60] > 0)


def test_population_refusals() raises:
    var typical = typical_western_diet()
    for variation in [-0.1, 2.1]:
        with assert_raises(contains="variation"):
            _ = virtual_population(typical, variation, 1, 1)
    for people in [0, 1000001]:
        with assert_raises(contains="1000000 people"):
            _ = virtual_population(typical, 0.1, people, 1)
    with assert_raises(contains="a diet before"):
        _ = impact_fraction(List[Diet](), List[Diet]())
    with assert_raises(contains="a diet before"):
        _ = impact_fraction([typical.copy()], List[Diet]())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
