# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Blood markers under a change of diet, and why the best diet is best.

The expected values come from the published equations: Mensink and others
(2003) for the fats, Brown and others (1999) for fiber, CKD-EPI 2021 for the
kidneys and Nathan and others (2008) for the glucose.
"""

from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.blood import (
    BASES,
    Basis,
    CREATININE,
    DietShift,
    FERRITIN,
    HBA1C,
    HDL,
    LDL,
    MARKERS,
    Marker,
    Reading,
    SODIUM,
    TRIGLYCERIDES,
    UREA_NITROGEN,
    URIC_ACID,
    VITAMIN_D,
    basis_name,
    filtration_rate,
    marker_facts,
    mean_glucose,
    predict,
    shift_between,
    urea_from_protein,
)
from extensions.nutrition.digestion import APPLE, Food
from extensions.nutrition.explain import (
    explain_change,
    explain_group,
    pressure_step,
)
from extensions.nutrition.foods import (
    FISH,
    GRAM64,
    LEGUMES,
    PROCESSED_MEAT,
    VEGETABLES,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import Plate, plate_of_diet, western_foods
from extensions.nutrition.requirements import (
    VITAMIN_B12,
    VITAMIN_C,
    VITAMIN_D3,
)
from std.math import inf
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import DAY64, Duration64, Energy64, Mass64, YEAR64


def _grams(value: Float64) -> Mass64:
    """Return a mass from grams."""
    return Mass64(value, GRAM64)


def _after(marker: Marker, level: Float64, shift: DietShift) raises -> Float64:
    """Return the predicted level of a marker that has an equation."""
    return predict(Reading(marker, level), shift).value().level


def _energy() raises -> Energy64:
    """Return the energy of a day of sitting."""
    return day_needs(Exercise(1, Duration64(0), Mass64(0))).energy


def test_every_marker_has_a_reaction() raises:
    for i in range(MARKERS):
        for sex in [MALE, FEMALE]:
            var facts = marker_facts(Marker(i), sex)
            assert_true(0 <= facts.low < facts.high)
            assert_true("=" in facts.reaction)
            assert_true(Bool(facts.reason))
            assert_true(Bool(facts.lever))
    for i in range(BASES):
        assert_true(Bool(basis_name(Basis(i))))


def test_the_fats_move_the_lipids() raises:
    # 5 percent of the energy from saturated to polyunsaturated fat.
    var swap = DietShift(saturated=-5, polyunsaturated=5)
    assert_almost_equal(_after(LDL, 140, swap), 140 - 9.861, atol=1e-3)
    assert_almost_equal(_after(HDL, 50, swap), 50 - 0.773, atol=1e-3)
    assert_almost_equal(
        _after(TRIGLYCERIDES, 150, swap), 150 - 2.214, atol=1e-3
    )
    # 0.057 mmol/L for each gram of soluble fiber.
    var oats = DietShift(soluble_fiber=_grams(5))
    assert_almost_equal(_after(LDL, 140, oats), 140 - 11.021, atol=1e-3)
    var oil = DietShift(omega3=_grams(4))
    assert_almost_equal(_after(TRIGLYCERIDES, 200, oil), 160, atol=1e-6)
    var mono = DietShift(monounsaturated=10)
    assert_almost_equal(_after(LDL, 140, mono), 140 - 3.480, atol=1e-3)


def test_protein_moves_the_urea() raises:
    # 12.8 g of nitrogen less 2.17 g, over 720 dL cleared in a day.
    var now = urea_from_protein(_grams(80), Mass64(70))
    assert_almost_equal(now.level, 10.63 / 0.72, atol=1e-6)
    var more = _after(UREA_NITROGEN, now.level, DietShift(protein=_grams(20)))
    var direct = urea_from_protein(_grams(100), Mass64(70))
    assert_almost_equal(more, direct.level, atol=1e-9)


def test_the_dash_diet_lowers_uric_acid_most_when_high() raises:
    var dash = DietShift(dash=True)
    var before: List[Float64] = [4.5, 5.5, 6.5, 7.5, 8.5]
    var steps: List[Float64] = [0.08, 0.12, 0.42, 0.44, 0.73]
    for i in range(len(before)):
        assert_almost_equal(
            _after(URIC_ACID, before[i], dash), before[i] - steps[i], atol=1e-9
        )
    assert_equal(_after(URIC_ACID, 6, DietShift()), 6)


def test_iron_and_vitamin_d_fill_the_stores() raises:
    # 1 mg more a day for 80 days is 80 mg, and 8 mg is 1 ng/mL.
    var iron = DietShift(absorbed_iron=_grams(1e-3))
    var later = predict(
        Reading(FERRITIN, 30), iron, Duration64(80, DAY64)
    ).value()
    assert_almost_equal(later.level, 40, atol=1e-9)
    var sun = DietShift(vitamin_d=_grams(10e-6))
    assert_almost_equal(_after(VITAMIN_D, 20, sun), 22.804, atol=1e-3)


def test_no_equation_gives_no_answer() raises:
    for marker in [HBA1C, CREATININE, SODIUM]:
        assert_false(predict(Reading(marker, 5), DietShift(dash=True)))


def test_kidneys_and_glucose_follow_their_equations() raises:
    # CKD-EPI 2021, worked by hand.
    var one = Reading(CREATININE, 1)
    assert_almost_equal(filtration_rate(one, 40, MALE), 97.6, atol=0.5)
    assert_almost_equal(filtration_rate(one, 40, FEMALE), 73.0, atol=0.5)
    var low = Reading(CREATININE, 0.6)
    assert_true(filtration_rate(low, 40, MALE) > 110)
    assert_almost_equal(mean_glucose(Reading(HBA1C, 7)), 154.2, atol=0.01)


def test_two_plates_give_a_shift() raises:
    var energy = _energy()
    var foods = western_foods()
    var west = plate_of_diet(typical_western_diet(), foods, energy)
    var best = plate_of_diet(optimal_diet(), foods, energy)
    var shift = shift_between(west, best, dash=True)
    assert_true(shift.saturated < -3)
    assert_true(shift.polyunsaturated > 3)
    assert_true(shift.soluble_fiber.to(GRAM64) > 5)
    assert_true(shift.dash)
    # And back again.
    var back = shift_between(best, west)
    assert_almost_equal(back.ldl_step(), -shift.ldl_step(), atol=1e-9)
    assert_true(back.ldl_step() > 15)


def test_the_best_diet_has_reasons() raises:
    var table = us_life_table(MALE)
    var energy = _energy()
    var foods = western_foods()
    var best = optimal_diet()
    var greens = explain_group(
        table, 20, best, VEGETABLES, Mass64(0), foods, energy
    )
    assert_true(VITAMIN_C in greens.lost)
    assert_true(greens.years.to(YEAR64) > 1)
    assert_true(greens.fiber.value < 0)
    var beans = explain_group(
        table, 20, best, LEGUMES, Mass64(0), foods, energy
    )
    assert_equal(len(beans.lost), 0)
    assert_true(0 < beans.by_risk < beans.by_fiber < 1)
    var fish = explain_group(table, 20, best, FISH, Mass64(0), foods, energy)
    assert_true(VITAMIN_B12 in fish.lost)
    # The Western diet is short of vitamin D already, so that is no reason.
    var poor = explain_group(
        table,
        20,
        typical_western_diet(),
        VEGETABLES,
        Mass64(0),
        foods,
        energy,
    )
    assert_true(VITAMIN_C in poor.lost)
    assert_false(VITAMIN_D3 in poor.lost)
    var salt = explain_group(
        table, 20, best, PROCESSED_MEAT, _grams(50), foods, energy
    )
    assert_true(salt.pressure > 0)
    var whole = explain_change(
        table, 20, best, typical_western_diet(), foods, energy
    )
    assert_almost_equal(whole.years.to(YEAR64), 12.8, atol=0.3)
    # Most of the effect has no cause in the model.
    assert_true(0 < whole.by_risk < 0.2)
    assert_true(whole.by_risk < whole.by_fiber < 0.5)


def test_the_same_diet_needs_no_reason() raises:
    var same = explain_change(
        us_life_table(MALE),
        20,
        optimal_diet(),
        optimal_diet(),
        western_foods(),
        _energy(),
    )
    assert_equal(same.by_risk, 0)
    assert_equal(same.by_fiber, 0)
    assert_equal(len(same.lost), 0)
    assert_equal(len(same.excess), 0)
    assert_equal(same.pressure, 0)


def test_blood_refuses_bad_input() raises:
    assert_false(Marker(-1).is_valid())
    assert_false(Basis(-1).is_valid())
    var still = DietShift()
    with assert_raises(contains="one of the 10 markers"):
        _ = Reading(Marker(MARKERS), 1)
    with assert_raises(contains="trials, balance"):
        _ = basis_name(Basis(BASES))
    with assert_raises(contains="sex is not valid"):
        _ = marker_facts(LDL, Sex(9))
    with assert_raises(contains="more than 0"):
        _ = Reading(LDL, 0)
    with assert_raises(contains="more than 0"):
        _ = Reading(LDL, inf[DType.float64]())
    with assert_raises(contains="-40 to 40"):
        _ = DietShift(saturated=-41)
    with assert_raises(contains="-40 to 40"):
        _ = DietShift(monounsaturated=41)
    with assert_raises(contains="Soluble fiber can"):
        _ = DietShift(soluble_fiber=_grams(11))
    with assert_raises(contains="creatinine"):
        _ = filtration_rate(Reading(LDL, 1), 40, MALE)
    with assert_raises(contains="18 to 120"):
        _ = filtration_rate(Reading(CREATININE, 1), 17, MALE)
    with assert_raises(contains="18 to 120"):
        _ = filtration_rate(Reading(CREATININE, 1), 121, MALE)
    with assert_raises(contains="sex is not valid"):
        _ = filtration_rate(Reading(CREATININE, 1), 40, Sex(9))
    with assert_raises(contains="no nitrogen"):
        _ = urea_from_protein(_grams(10), Mass64(70))
    with assert_raises(contains="5 to 250"):
        _ = urea_from_protein(_grams(80), Mass64(70), 4)
    with assert_raises(contains="5 to 250"):
        _ = urea_from_protein(_grams(80), Mass64(70), 251)
    with assert_raises(contains="HbA1c of 3"):
        _ = mean_glucose(Reading(LDL, 5))
    with assert_raises(contains="HbA1c of 3"):
        _ = mean_glucose(Reading(HBA1C, 2))
    with assert_raises(contains="365 days"):
        _ = predict(Reading(LDL, 100), still, Duration64(-1))
    with assert_raises(contains="365 days"):
        _ = predict(Reading(LDL, 100), still, Duration64(366, DAY64))
    with assert_raises(contains="too large"):
        _ = predict(Reading(LDL, 10), DietShift(soluble_fiber=_grams(10)))
    var nothing = Plate(List[Food](), List[Mass64]())
    var apple = Plate([APPLE], [Mass64(1)])
    with assert_raises(contains="same energy"):
        _ = shift_between(nothing, nothing)
    with assert_raises(contains="same energy"):
        _ = shift_between(apple, Plate([APPLE], [Mass64(2)]))
    assert_equal(pressure_step(apple, apple), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
