# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What a cell holds, and what too much of a food does.

The values come from the studies that the modules name. Some known totals of
the human body check the contents of the animal tissues.
"""

from extensions.nutrition.digestion import (
    APPLE,
    BEEF,
    COLA,
    EGG,
    FRANKFURTER,
    Food,
    SALMON,
    SPINACH,
    WHITE_BREAD,
)
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.harm import (
    ARTERY_PLAQUE,
    COLON_CANCER,
    GENES_AND_TRIALS,
    HARMS,
    Harm,
    IRREGULAR_HEARTBEAT,
    KIDNEY_STONES,
    PROOFS,
    Proof,
    STROKE,
    TYPE_2_DIABETES,
    cholesterol_ldl_step,
    food_cholesterol,
    harm_facts,
    harm_risk,
    lifelong_heart_risk,
    open_area,
    passes_limit,
    plaque_growth,
    plaque_trials,
    plate_cholesterol,
    proof_name,
    treated_heart_risk,
)
from extensions.nutrition.molecules import (
    CHOLESTEROL_HELD,
    DHA_HELD,
    IRON_HELD,
    ISOLEUCINE_HELD,
    LINOLEIC_HELD,
    LINOLENIC_HELD,
    MOLECULES,
    Molecule,
    POTASSIUM_HELD,
    PROTEIN_HELD,
    THIAMIN_HELD,
    VITAMIN_B12_HELD,
    VITAMIN_D_HELD,
    VITAMIN_K_HELD,
    WATER_HELD,
    atp_turnover,
    body_requirement,
    days_of_stock,
    holds,
    molecule_job,
    molecule_name,
    oxygen_use,
    stock,
)
from extensions.nutrition.needs import (
    CELL_TYPES,
    CellType,
    FAT_CELL,
    LIVER_CELL,
    MUSCLE_FIBER,
    NEURON,
    RED_CELL,
    cell_tissue,
)
from extensions.nutrition.plate import Plate
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import DAY64, Mass64


def _plate(foods: List[Food], grams: List[Float64]) raises -> Plate:
    """Return a plate from grams."""
    var masses = List[Mass64]()
    for one in grams:
        masses.append(Mass64(one, GRAM64))
    return Plate(foods.copy(), masses^)


def test_every_molecule_has_a_name_and_a_cell() raises:
    for i in range(MOLECULES):
        var molecule = Molecule(i)
        assert_true(Bool(molecule_name(molecule)))
        assert_true(Bool(molecule_job(molecule)))
        var found = 0
        for k in range(CELL_TYPES):
            var one = holds(CellType(k), molecule)
            if one:
                assert_true(one.value().value >= 0)
                found += 1 if one.value().value > 0 else 0
        assert_true(found > 0)


def test_the_parts_fit_in_the_cell() raises:
    # Water, protein and fat are most of a tissue, and never more than it.
    for i in range(CELL_TYPES):
        var cell = CellType(i)
        var bulk = 0.0
        for k in range(3):
            var part = stock(cell, Molecule(k))
            bulk += part.value().value if part else 0.0
        var share = bulk / cell_tissue(cell).tissue.value
        assert_true(0.92 < share < 1.01)


def test_the_stocks_agree_with_the_human_body() raises:
    # A brain holds about 25 g of cholesterol, a fifth of the body's.
    var brain = stock(NEURON, CHOLESTEROL_HELD).value().to(GRAM64)
    assert_true(20 < brain < 35)
    # The iron of all hemoglobin is about 2.5 g.
    var iron = stock(RED_CELL, IRON_HELD).value().to(GRAM64)
    assert_almost_equal(iron, 2.6, atol=0.01)
    # Most of the 130 g of potassium of the body is in muscle.
    var potassium = stock(MUSCLE_FIBER, POTASSIUM_HELD).value().to(GRAM64)
    assert_true(80 < potassium < 110)
    # Thiamin runs out in weeks, and vitamin B12 lasts much longer.
    var thiamin = days_of_stock(MUSCLE_FIBER, THIAMIN_HELD).value()
    var cobalamin = days_of_stock(LIVER_CELL, VITAMIN_B12_HELD).value()
    assert_true(10 < thiamin.to(DAY64) < 30)
    assert_true(cobalamin.to(DAY64) > 150)
    # Human hemoglobin has no isoleucine.
    assert_equal(holds(RED_CELL, ISOLEUCINE_HELD).value().value, 0)


def test_the_body_makes_some_molecules() raises:
    assert_false(Bool(body_requirement(CHOLESTEROL_HELD)))
    assert_false(Bool(days_of_stock(NEURON, CHOLESTEROL_HELD)))
    assert_false(Bool(holds(NEURON, VITAMIN_D_HELD)))
    assert_false(Bool(stock(NEURON, VITAMIN_D_HELD)))
    assert_false(Bool(days_of_stock(NEURON, VITAMIN_D_HELD)))
    assert_equal(body_requirement(WATER_HELD).value().value, 3.7)
    for pair in [
        (PROTEIN_HELD, 56.0),
        (DHA_HELD, 0.25),
        (IRON_HELD, 8e-3),
        (LINOLEIC_HELD, 17.0),
        (LINOLENIC_HELD, 1.6),
        (POTASSIUM_HELD, 3.4),
        (VITAMIN_K_HELD, 120e-6),
    ]:
        var need = body_requirement(pair[0]).value().to(GRAM64)
        assert_almost_equal(need, pair[1], rtol=1e-9)


def test_oxygen_and_atp_follow_the_energy() raises:
    assert_equal(oxygen_use(RED_CELL).value, 0)
    var brain = oxygen_use(NEURON).to(GRAM64) * cell_tissue(NEURON).count
    # 336 kcal at 2805 kJ for six moles of oxygen.
    assert_almost_equal(brain, 336 * 4.184 / 2805 * 6 * 31.998, rtol=1e-3)
    var fat = atp_turnover(FAT_CELL).value
    assert_almost_equal(
        fat / oxygen_use(FAT_CELL).value,
        29.85 * 507.18 / (6 * 31.998),
        rtol=1e-9,
    )
    # Two ATP for each glucose, at 304 fg of glucose in a day.
    var red = atp_turnover(RED_CELL).to(GRAM64)
    assert_almost_equal(red, 303.5e-15 / 180.156 * 2 * 507.18, rtol=1e-2)


def test_molecules_refuse_bad_input() raises:
    assert_false(Molecule(-1).is_valid())
    with assert_raises(contains="one of the 40 molecules"):
        _ = molecule_name(Molecule(MOLECULES))
    with assert_raises(contains="one of the 40 molecules"):
        _ = holds(NEURON, Molecule(-1))
    with assert_raises(contains="one of the 5 types"):
        _ = stock(CellType(CELL_TYPES), WATER_HELD)


def test_every_harm_has_a_way_and_a_proof() raises:
    for i in range(HARMS):
        var facts = harm_facts(Harm(i))
        for text in [
            facts.name,
            facts.food,
            facts.organ,
            facts.first,
            facts.then,
            facts.finding,
        ]:
            assert_true(Bool(text))
        assert_true("=" in facts.reaction)
        assert_true(Bool(proof_name(facts.proof)))
    assert_equal(proof_name(GENES_AND_TRIALS), "genes and drug trials")


def test_more_of_a_food_gives_more_risk() raises:
    var none = _plate([APPLE], [100])
    var meat = _plate([FRANKFURTER, BEEF, COLA], [50, 100, 250])
    assert_equal(harm_risk(TYPE_2_DIABETES, none).value(), 1)
    assert_almost_equal(
        harm_risk(TYPE_2_DIABETES, meat).value(), 1.21 * 1.37 * 1.17, rtol=1e-9
    )
    assert_almost_equal(
        harm_risk(COLON_CANCER, meat).value(), 1.17 * 1.12, rtol=1e-9
    )
    assert_false(Bool(harm_risk(ARTERY_PLAQUE, meat)))
    var empty = _plate(List[Food](), List[Float64]())
    assert_equal(harm_risk(COLON_CANCER, empty).value(), 1)
    # Only the sodium above 1500 mg counts.
    assert_equal(harm_risk(STROKE, none).value(), 1)
    var salty = harm_risk(STROKE, _plate([WHITE_BREAD], [900])).value()
    assert_true(1.2 < salty < 1.5)


def test_a_plate_can_pass_a_level() raises:
    assert_true(passes_limit(KIDNEY_STONES, _plate([SPINACH], [30])))
    assert_false(passes_limit(KIDNEY_STONES, _plate([SPINACH], [5])))
    assert_true(passes_limit(IRREGULAR_HEARTBEAT, _plate([SALMON], [100])))
    assert_false(passes_limit(IRREGULAR_HEARTBEAT, _plate([SALMON], [50])))
    assert_false(passes_limit(STROKE, _plate([SALMON], [500])))


def test_cholesterol_in_food_moves_ldl_a_little() raises:
    assert_equal(food_cholesterol(EGG), 372)
    var egg = _plate([EGG], [50])
    assert_almost_equal(plate_cholesterol(egg), 186, rtol=1e-9)
    var none = _plate(List[Food](), List[Float64]())
    assert_equal(plate_cholesterol(none), 0)
    assert_almost_equal(cholesterol_ldl_step(none, egg), 3.534, rtol=1e-9)


def test_a_life_of_high_ldl_counts_more_than_five_years() raises:
    assert_almost_equal(lifelong_heart_risk(100, 138.67), 0.455, rtol=1e-9)
    assert_almost_equal(treated_heart_risk(100, 138.67), 0.78, rtol=1e-9)
    assert_true(lifelong_heart_risk(160, 100) > treated_heart_risk(160, 100))


def test_plaque_follows_ldl_in_the_trials() raises:
    # The line of least squares, by hand from the five arms.
    assert_almost_equal(
        plaque_growth(100) - plaque_growth(60), 0.45634, atol=1e-4
    )
    assert_true(plaque_growth(60) < 0 < plaque_growth(110))
    for trial in plaque_trials():
        assert_true(abs(plaque_growth(trial.ldl) - trial.growth) < 0.2)


def test_an_artery_hides_plaque_to_forty_percent() raises:
    assert_equal(open_area(0), 1)
    assert_equal(open_area(1), 0)
    assert_true(open_area(0.4) > 0.92)
    assert_true(open_area(0.6) < 0.63)


def test_harm_refuses_bad_input() raises:
    var none = _plate([APPLE], [100])
    assert_false(Harm(-1).is_valid())
    assert_false(Proof(-1).is_valid())
    with assert_raises(contains="one of the 9 harms"):
        _ = harm_facts(Harm(HARMS))
    with assert_raises(contains="one of the 9 harms"):
        _ = harm_risk(Harm(-1), none)
    with assert_raises(contains="one of the 9 harms"):
        _ = passes_limit(Harm(-1), none)
    with assert_raises(contains="one of the 4 kinds"):
        _ = proof_name(Proof(PROOFS))
    with assert_raises(contains="one of the 16 foods"):
        _ = food_cholesterol(Food(-1))
    with assert_raises(contains="20 to 400"):
        _ = lifelong_heart_risk(10, 100)
    with assert_raises(contains="20 to 400"):
        _ = treated_heart_risk(100, 500)
    with assert_raises(contains="35 to 120"):
        _ = plaque_growth(30)
    with assert_raises(contains="35 to 120"):
        _ = plaque_growth(130)
    with assert_raises(contains="from 0 to 1"):
        _ = open_area(-0.1)
    with assert_raises(contains="from 0 to 1"):
        _ = open_area(1.1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
