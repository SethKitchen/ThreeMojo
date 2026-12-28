# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What one cell needs, what becomes of a food, and plates that meet needs.

The energies of the foods are those of the USDA table. The model finds them
again from the parts of the food, with the factors of the Atwater system. The
masses of each digestion balance, because the reactions do.
"""

from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.digestion import (
    APPLE,
    BEEF,
    BROCCOLI,
    COLA,
    EGG,
    FOODS,
    Food,
    Formula,
    GLUCOSE_FORMULA,
    LENTILS,
    OLIVE_OIL,
    SALMON,
    SPINACH,
    TAP_WATER,
    WHITE_BREAD,
    WHOLE_WHEAT_BREAD,
    composition,
    digest,
    glucose_energy,
    glucose_for,
    oxidize,
)
from extensions.nutrition.foods import (
    FISH,
    FRUITS,
    GRAM64,
    KILOJOULE64,
    WHOLE_GRAINS,
    optimal_diet,
)
from extensions.nutrition.needs import (
    AMINO_ACIDS,
    CELL_TYPES,
    CellType,
    DERIVED,
    DHA,
    DayNeeds,
    Evidence,
    Exercise,
    GLUCOSE,
    IRON,
    LIVER_CELL,
    MEASURED,
    MUSCLE_FIBER,
    NEURON,
    NUTRIENTS,
    Nutrient,
    RED_CELL,
    SWEAT_SODIUM,
    WATER,
    body_need,
    cell_need,
    cell_nutrients,
    cell_tissue,
    daily_intake,
    day_needs,
    evidence_name,
    excess,
    exercise_need,
    shortage,
)
from extensions.nutrition.plate import (
    FEWEST_GRAMS,
    LONGEST_LIFE,
    Plate,
    PlateGoal,
    food_group,
    long_life_foods,
    plan_plate,
    plate_of_diet,
    western_foods,
)
from extensions.nutrition.requirements import (
    MICRONUTRIENTS,
    Micronutrient,
    SODIUM_SALT,
    VITAMIN_A,
    VITAMIN_C,
    VITAMIN_D3,
    all_micronutrients,
    food_content,
    requirement,
)
from std.math import inf, nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import (
    DAY64,
    Duration64,
    Mass64,
)


def _grams(value: Float64) -> Mass64:
    """Return a mass from grams."""
    return Mass64(value, GRAM64)


def _still() raises -> Exercise:
    """Return a day with no exercise."""
    return Exercise(1, Duration64(0), Mass64(0))


def _run() raises -> Exercise:
    """Return a run of one hour with 1 kg of sweat."""
    return Exercise(8.3, Duration64(1.0 / 24, DAY64), Mass64(1))


def test_digestion_keeps_the_mass() raises:
    for i in range(FOODS):
        var fate = digest(Food(i), _grams(10))
        assert_almost_equal(
            fate.mass_in().value, fate.mass_out().value, atol=1e-12
        )
        assert_true(fate.stool.value >= 0)


def test_spinach_becomes_water_and_little_glucose() raises:
    var fate = digest(SPINACH, _grams(10))
    assert_almost_equal(fate.glucose_share(), 0.0150, atol=5e-4)
    assert_almost_equal(fate.food_water.to(GRAM64), 9.14, atol=0.01)
    assert_almost_equal(fate.carbon_dioxide.to(GRAM64), 0.884, atol=5e-3)
    assert_equal(digest(OLIVE_OIL, _grams(10)).glucose_share(), 0)
    assert_equal(digest(APPLE, _grams(0)).glucose_share(), 0)
    assert_true(digest(WHOLE_WHEAT_BREAD, _grams(10)).glucose_share() > 0.35)


def test_the_energy_of_a_food_agrees_with_its_parts() raises:
    # The table uses a factor for each food, and this uses the general ones
    # of 4, 4 and 9 kcal. They agree to 5 percent when most of it digests.
    for food in [LENTILS, SALMON, OLIVE_OIL, EGG, WHITE_BREAD, BEEF]:
        var parts = composition(food)
        var kilocalories = parts.energy.to(KILOJOULE64) / 4.184
        var sum = 4 * (parts.protein + parts.carbohydrate) + 9 * parts.fat
        assert_almost_equal(sum, kilocalories, rtol=0.05)


def test_the_fats_of_a_food_fit_in_its_fat() raises:
    for i in range(FOODS):
        var parts = composition(Food(i))
        var known = (
            parts.saturated + parts.monounsaturated + parts.polyunsaturated
        )
        assert_true(known <= parts.fat + 1e-9)
        assert_true(parts.portion_mass.value > 0)
        assert_true(parts.starch() >= 0)
    assert_equal(composition(SALMON).starch(), 0)


def test_glucose_burns_with_six_oxygens() raises:
    var burn = oxidize(GLUCOSE_FORMULA, _grams(180.156))
    assert_almost_equal(burn.oxygen.to(GRAM64), 6 * 31.998, rtol=1e-4)
    assert_almost_equal(burn.carbon_dioxide.to(GRAM64), 6 * 44.009, rtol=1e-4)
    assert_almost_equal(burn.water.to(GRAM64), 6 * 18.015, rtol=1e-4)
    assert_equal(burn.urea.value, 0)
    assert_equal(burn.sulfate.value, 0)
    var energy = glucose_energy(_grams(180.156))
    assert_almost_equal(energy.to(KILOJOULE64), 2805, rtol=1e-4)
    assert_almost_equal(glucose_for(energy).to(GRAM64), 180.156, rtol=1e-9)


def test_digestion_refuses_bad_input() raises:
    assert_false(Food(-1).is_valid())
    assert_false(Food(FOODS).is_valid())
    with assert_raises(contains="one of the 16 foods"):
        _ = digest(Food(FOODS), _grams(1))
    with assert_raises(contains="finite and not negative"):
        _ = digest(APPLE, _grams(-1))
    with assert_raises(contains="finite and not negative"):
        _ = digest(APPLE, Mass64(inf[DType.float64]()))
    with assert_raises(contains="at least one atom"):
        _ = oxidize(Formula(0, 0, 0, 0, 0), _grams(1))


def test_cell_needs_match_the_studies() raises:
    assert_almost_equal(body_need(NEURON, GLUCOSE).to(GRAM64), 129, atol=1)
    # The measured rate of the red cells, 0.78 µmol for each mL in an hour.
    assert_almost_equal(body_need(RED_CELL, GLUCOSE).to(GRAM64), 7.6, atol=0.1)
    # The marrow takes 20 to 25 mg of iron in a day.
    var iron = body_need(RED_CELL, IRON).to(GRAM64) * 1000
    assert_true(20 < iron < 25)
    assert_almost_equal(body_need(NEURON, DHA).to(GRAM64), 3.8e-3, rtol=1e-9)
    assert_almost_equal(
        body_need(LIVER_CELL, AMINO_ACIDS).to(GRAM64), 10.5, rtol=1e-9
    )
    assert_almost_equal(
        body_need(MUSCLE_FIBER, AMINO_ACIDS).to(GRAM64), 67.2, rtol=1e-6
    )
    assert_true(cell_need(NEURON, GLUCOSE).evidence == MEASURED)
    assert_true(cell_need(MUSCLE_FIBER, GLUCOSE).evidence == DERIVED)


def test_every_listed_need_has_an_answer() raises:
    for i in range(CELL_TYPES):
        var cell = CellType(i)
        for nutrient in cell_nutrients(cell):
            var need = cell_need(cell, nutrient)
            assert_true(need.amount.value > 0)
            assert_true("=" in need.reaction)
            assert_true(Bool(need.use))


def test_exercise_adds_fuel_and_water() raises:
    var run = _run()
    # 7.3 MET above rest for one hour at 70 kg.
    assert_almost_equal(run.energy().to(KILOJOULE64), 511 * 4.184, rtol=1e-6)
    assert_true(exercise_need(MUSCLE_FIBER, GLUCOSE, run).value > 0)
    assert_true(exercise_need(NEURON, WATER, run).value > 0)
    assert_equal(exercise_need(NEURON, GLUCOSE, run).value, 0)
    assert_equal(exercise_need(MUSCLE_FIBER, IRON, run).value, 0)
    var rest = day_needs(_still())
    var hard = day_needs(run)
    assert_almost_equal(hard.water.value - rest.water.value, 1, atol=1e-9)
    assert_almost_equal(rest.energy.to(KILOJOULE64) / 4.184, 2362, atol=2)
    assert_almost_equal(hard.energy.to(KILOJOULE64) / 4.184, 2873, atol=2)


def test_intakes_differ_by_sex() raises:
    assert_true(
        daily_intake(IRON, FEMALE).value > daily_intake(IRON, MALE).value
    )
    assert_true(
        daily_intake(WATER, FEMALE).value < daily_intake(WATER, MALE).value
    )
    assert_true(
        daily_intake(AMINO_ACIDS, FEMALE).value
        < daily_intake(AMINO_ACIDS, MALE).value
    )
    for i in range(NUTRIENTS):
        assert_true(Bool(shortage(Nutrient(i))))
        assert_true(Bool(excess(Nutrient(i))))
    assert_equal(evidence_name(MEASURED), "measured")
    assert_equal(evidence_name(DERIVED), "derived")


def test_needs_refuse_bad_input() raises:
    assert_false(CellType(-1).is_valid())
    assert_false(Nutrient(-1).is_valid())
    assert_false(Evidence(-1).is_valid())
    with assert_raises(contains="one of the 5 types"):
        _ = cell_tissue(CellType(CELL_TYPES))
    with assert_raises(contains="one of the 5 nutrients"):
        _ = shortage(Nutrient(5))
    with assert_raises(contains="measured or derived"):
        _ = evidence_name(Evidence(2))
    with assert_raises(contains="no need of this nutrient"):
        _ = cell_need(NEURON, IRON)
    with assert_raises(contains="sex is not valid"):
        _ = daily_intake(IRON, Sex(9))
    with assert_raises(contains="1 to 25"):
        _ = Exercise(0.5, Duration64(1), Mass64(0))
    with assert_raises(contains="1 to 25"):
        _ = Exercise(26, Duration64(1), Mass64(0))
    with assert_raises(contains="one day"):
        _ = Exercise(2, Duration64(-1), Mass64(0))
    with assert_raises(contains="one day"):
        _ = Exercise(2, Duration64(2, DAY64), Mass64(0))
    with assert_raises(contains="20 kg"):
        _ = Exercise(2, Duration64(1), Mass64(-1))
    with assert_raises(contains="20 kg"):
        _ = Exercise(2, Duration64(1), Mass64(21))
    with assert_raises(contains="1 to 2.5"):
        _ = day_needs(_still(), 0.9)
    with assert_raises(contains="1 to 2.5"):
        _ = day_needs(_still(), 2.6)


def test_the_requirements_have_a_job_and_a_range() raises:
    var all = all_micronutrients()
    assert_equal(len(all), MICRONUTRIENTS)
    for i in range(len(all)):
        assert_equal(all[i].value, i)
        var need = requirement(all[i])
        assert_true(0 < need.least < need.most)
        assert_true(Bool(need.job))
        assert_equal(food_content(TAP_WATER, all[i]), 0)
    assert_equal(food_content(BROCCOLI, VITAMIN_C), 89.2)
    assert_equal(food_content(SALMON, VITAMIN_D3), 9.4)
    assert_false(Micronutrient(-1).is_valid())
    with assert_raises(contains="33 micronutrients"):
        _ = requirement(Micronutrient(MICRONUTRIENTS))
    with assert_raises(contains="one of the 16 foods"):
        _ = food_content(Food(-1), VITAMIN_C)


def _meets(plate: Plate, needs: DayNeeds) raises:
    """Check that a plate brings the needs."""
    var got = plate.brings()
    assert_almost_equal(got.energy.value, needs.energy.value, rtol=1e-6)
    assert_true(got.glucose.value >= needs.glucose.value * (1 - 1e-6))
    assert_true(got.amino_acids.value >= needs.amino_acids.value * (1 - 1e-6))
    assert_true(got.iron.value >= needs.iron.value * (1 - 1e-6))
    assert_true(got.dha.value >= needs.dha.value * (1 - 1e-6))
    assert_true(got.water.value >= needs.water.value * (1 - 1e-6))


def test_the_least_food_misses_the_small_needs() raises:
    var needs = day_needs(_still())
    var plate = plan_plate(needs, long_life_foods(), FEWEST_GRAMS)
    _meets(plate, needs)
    assert_true(VITAMIN_C in plate.shortages())
    var full = plan_plate(
        needs, long_life_foods(), FEWEST_GRAMS, all_micronutrients()
    )
    _meets(full, needs)
    assert_equal(len(full.shortages()), 0)
    assert_equal(len(full.overages()), 0)


def test_the_longest_life_plate_meets_every_need() raises:
    var needs = day_needs(_still())
    var plate = plan_plate(
        needs, western_foods(), LONGEST_LIFE, all_micronutrients()
    )
    _meets(plate, needs)
    assert_equal(len(plate.shortages()), 0)
    var fruit = 0.0
    for i in range(len(plate.foods)):
        var grams = plate.masses[i].to(GRAM64)
        if plate.foods[i] == COLA or plate.foods[i] == BEEF:
            assert_almost_equal(grams, 0, atol=1e-6)
        if plate.foods[i] == APPLE:
            fruit = grams
    assert_true(350 < fruit < 500)


def test_a_run_needs_more_of_each_food_and_salt() raises:
    var needs = day_needs(_run())
    var sodium = _grams(SWEAT_SODIUM)
    var plate = plan_plate(
        needs, long_life_foods(), LONGEST_LIFE, all_micronutrients(), sodium
    )
    _meets(plate, needs)
    assert_true(plate.content(SODIUM_SALT) >= 1500 + 920 - 1e-3)
    assert_true(plate.content(SODIUM_SALT) <= 2300 + 920 + 1e-3)
    assert_true(SODIUM_SALT in plate.overages())


def test_one_vegetable_leaves_the_best_diet_short_of_vitamin_a() raises:
    var energy = day_needs(_still()).energy
    var foods = List[Food]()
    for food in long_life_foods():
        if food != SPINACH:
            foods.append(food)
    var one = plate_of_diet(optimal_diet(), foods, energy)
    assert_true(VITAMIN_A in one.shortages())
    var two = plate_of_diet(optimal_diet(), long_life_foods(), energy)
    assert_equal(len(two.shortages()), 0)
    assert_almost_equal(two.brings().energy.value, energy.value, rtol=1e-9)
    # The two vegetables share the group.
    assert_almost_equal(two.masses[1].value, two.masses[2].value, rtol=1e-9)


def test_an_empty_plate_brings_nothing() raises:
    var plate = Plate(List[Food](), List[Mass64](), Mass64(1))
    assert_equal(plate.brings().water.value, 1)
    assert_equal(plate.brings().energy.value, 0)
    assert_equal(plate.content(VITAMIN_C), 0)
    assert_equal(len(plate.shortages()), MICRONUTRIENTS)
    with assert_raises(contains="33 micronutrients"):
        _ = plate.content(Micronutrient(-1))


def test_plates_refuse_bad_input() raises:
    var needs = day_needs(_still())
    assert_false(PlateGoal(-1).is_valid())
    assert_true(food_group(SALMON) == FISH)
    assert_true(food_group(APPLE) == FRUITS)
    assert_true(food_group(WHOLE_WHEAT_BREAD) == WHOLE_GRAINS)
    with assert_raises(contains="no food group"):
        _ = food_group(TAP_WATER)
    with assert_raises(contains="needs one mass"):
        _ = Plate([APPLE], List[Mass64]())
    with assert_raises(contains="one of the 16 foods"):
        _ = Plate([Food(99)], [Mass64(1)])
    with assert_raises(contains="mass on a plate"):
        _ = Plate([APPLE], [Mass64(-1)])
    with assert_raises(contains="mass on a plate"):
        _ = Plate([APPLE], [Mass64(1)], Mass64(nan[DType.float64]()))
    with assert_raises(contains="plate goal"):
        _ = plan_plate(needs, long_life_foods(), PlateGoal(2))
    with assert_raises(contains="foods to choose"):
        _ = plan_plate(needs, List[Food](), LONGEST_LIFE)
    with assert_raises(contains="there once"):
        _ = plan_plate(needs, [APPLE, SALMON, APPLE], LONGEST_LIFE)
    with assert_raises(contains="No mix"):
        _ = plan_plate(needs, [APPLE], LONGEST_LIFE)
    with assert_raises(contains="mass on a plate"):
        _ = plan_plate(
            needs, [APPLE], LONGEST_LIFE, List[Micronutrient](), Mass64(-1)
        )
    var iron = needs
    iron.iron = _grams(0.05)
    with assert_raises(contains="above its limit"):
        _ = plan_plate(iron, long_life_foods(), LONGEST_LIFE)
    with assert_raises(contains="give no energy"):
        _ = plate_of_diet(optimal_diet(), List[Food](), needs.energy)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
