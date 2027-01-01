# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The blood pressure, the DASH score and the risk of the heart.

The risks are those of the PREVENT calculator of the American Heart
Association, which shows one decimal of a percent. They come from the tests of
pyprevent 0.1.7. The drops and the targets are those of the cited studies.
"""

from extensions.health.blood_pressure import (
    AEROBIC_TRAINING,
    BloodPressure,
    DRINK,
    ELEVATED_PRESSURE,
    HOLD_TRAINING,
    INTERVAL_TRAINING,
    MIXED_TRAINING,
    MMHG64,
    NORMAL_PRESSURE,
    PRESSURE_LEVELS,
    PressureDrop,
    PressureLevel,
    SEVERE_PRESSURE,
    STAGE_ONE,
    STAGE_TWO,
    STRENGTH_TRAINING,
    TRAININGS,
    Training,
    alcohol_drop,
    dash_drop,
    home_pressure,
    level_name,
    potassium_drop,
    pressure_level,
    sodium_drop,
    together,
    training_drop,
    weight_drop,
)
from extensions.health.heart_risk import (
    ANY_HEART_EVENT,
    ATTACK_OR_STROKE,
    DRUG_RISK,
    HEART_EVENTS,
    HEART_FAILURE,
    HeartEvent,
    RISK_SPANS,
    RiskFactors,
    RiskSpan,
    TEN_YEARS,
    THIRTY_YEARS,
    heart_risk,
)
from extensions.health.instant import Day, Instant, calendar_day
from extensions.health.records import HealthData, Sample
from extensions.health.signals import DIASTOLIC, SYSTOLIC
from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.dash import (
    DASH_ACCORD,
    DASH_PARTS,
    DashIntake,
    MEAN_DASH_SCORE,
    dash_parts,
    dash_score,
)
from extensions.nutrition.foods import GRAM64, KILOGRAM64, KILOJOULE64
from std.math import inf, nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Duration64, Energy64, Mass64, Pressure64, YEAR64


def _pressure(systolic: Float64, diastolic: Float64) raises -> BloodPressure:
    """Return a blood pressure in mmHg."""
    return BloodPressure(
        Pressure64(systolic, MMHG64), Pressure64(diastolic, MMHG64)
    )


def _require_drop(
    drop: PressureDrop, systolic: Float64, diastolic: Float64
) raises:
    """Compare a drop with two numbers in mmHg."""
    assert_almost_equal(drop.systolic.to(MMHG64), systolic, atol=1e-9)
    assert_almost_equal(drop.diastolic.to(MMHG64), diastolic, atol=1e-9)


def _person(
    sex: Sex,
    age: Float64 = 40,
    cholesterol: Float64 = 200,
    hdl: Float64 = 50,
    systolic: Float64 = 120,
    body_mass_index: Float64 = 25,
    filtration: Float64 = 70,
    diabetes: Bool = True,
    smoker: Bool = True,
    pressure_drug: Bool = True,
    statin: Bool = True,
) raises -> RiskFactors:
    """Return the first person of the tests of pyprevent, or a change of it."""
    return RiskFactors(
        sex,
        Duration64(age, YEAR64),
        cholesterol=cholesterol,
        hdl=hdl,
        systolic=Pressure64(systolic, MMHG64),
        body_mass_index=body_mass_index,
        filtration=filtration,
        diabetes=diabetes,
        smoker=smoker,
        pressure_drug=pressure_drug,
        statin=statin,
    )


def _require_risk(
    person: RiskFactors, event: HeartEvent, span: RiskSpan, percent: Float64
) raises:
    """Compare a risk with a percentage that has one decimal."""
    assert_almost_equal(
        100 * heart_risk(person, event, span), percent, atol=0.1
    )


def test_levels_follow_the_guideline() raises:
    var rows: List[Tuple[Float64, Float64, PressureLevel]] = [
        (119.0, 79.0, NORMAL_PRESSURE),
        (120.0, 79.0, ELEVATED_PRESSURE),
        (129.0, 79.0, ELEVATED_PRESSURE),
        (118.0, 80.0, STAGE_ONE),
        (130.0, 70.0, STAGE_ONE),
        (139.0, 89.0, STAGE_ONE),
        (140.0, 70.0, STAGE_TWO),
        (118.0, 90.0, STAGE_TWO),
        (180.0, 120.0, STAGE_TWO),
        (181.0, 100.0, SEVERE_PRESSURE),
        (150.0, 121.0, SEVERE_PRESSURE),
    ]
    for row in rows:
        var level = pressure_level(_pressure(row[0], row[1]))
        assert_equal(level.value, row[2].value)
    assert_true(STAGE_ONE < STAGE_TWO)
    assert_equal(level_name(NORMAL_PRESSURE), "normal")
    assert_equal(level_name(SEVERE_PRESSURE), "severe hypertension")
    for bad in [-1, PRESSURE_LEVELS]:
        with assert_raises(contains="5 levels"):
            _ = level_name(PressureLevel(bad))


def test_a_blood_pressure_is_in_range() raises:
    for bad in [49.0, 301.0, nan[DType.float64]()]:
        with assert_raises(contains="from 50 to 300"):
            _ = _pressure(bad, 40)
    for bad in [19.0, 120.0, nan[DType.float64]()]:
        with assert_raises(contains="from 20 to the systolic"):
            _ = _pressure(120, bad)


def _reading(
    mut data: HealthData, day: Day, hour: Int, upper: Float64, lower: Float64
) raises:
    """Add a pair of readings."""
    var start = Instant(day.value * 86400 + hour * 3600, 0)
    data.add_sample(SYSTOLIC, Sample(start, Duration64(0), upper, 0))
    data.add_sample(DIASTOLIC, Sample(start, Duration64(0), lower, 0))


def test_a_mean_at_home_leaves_out_the_first_day() raises:
    var data = HealthData()
    _ = data.add_source("cuff", False)
    var first = calendar_day(2026, 3, 1)
    assert_false(home_pressure(data, first, first.plus(6)))
    _reading(data, first, 8, 160, 100)
    _reading(data, first, 20, 150, 96)
    var one = home_pressure(data, first, first.plus(6)).value()
    assert_equal(one.days, 1)
    assert_equal(one.readings, 2)
    assert_false(one.is_enough())
    assert_almost_equal(one.pressure.systolic.to(MMHG64), 155, atol=1e-9)
    _reading(data, first.plus(1), 8, 140, 90)
    _reading(data, first.plus(2), 8, 130, 80)
    var three = home_pressure(data, first, first.plus(6)).value()
    assert_equal(three.days, 3)
    assert_equal(three.readings, 2)
    assert_false(three.is_enough())
    _reading(data, first.plus(1), 20, 138, 88)
    _reading(data, first.plus(2), 20, 132, 82)
    # A reading outside the days, and a systolic one with no partner.
    _reading(data, first.plus(-1), 8, 200, 110)
    _reading(data, first.plus(9), 8, 200, 110)
    var start = Instant(first.plus(1).value * 86400 + 9 * 3600, 0)
    data.add_sample(SYSTOLIC, Sample(start, Duration64(0), 199, 0))
    var full = home_pressure(data, first, first.plus(6)).value()
    assert_equal(full.days, 3)
    assert_equal(full.readings, 4)
    assert_true(full.is_enough())
    assert_almost_equal(full.pressure.systolic.to(MMHG64), 135, atol=1e-9)
    assert_almost_equal(full.pressure.diastolic.to(MMHG64), 85, atol=1e-9)
    with assert_raises(contains="in order"):
        _ = home_pressure(data, first, first.plus(-1))


def test_a_last_systolic_reading_needs_a_partner() raises:
    var data = HealthData()
    _ = data.add_source("cuff", False)
    var day = calendar_day(2026, 3, 1)
    _reading(data, day, 8, 140, 90)
    var late = Instant(day.value * 86400 + 72000, 0)
    data.add_sample(SYSTOLIC, Sample(late, Duration64(0), 199, 0))
    assert_equal(home_pressure(data, day, day).value().readings, 1)


def test_drops_are_those_of_the_trials() raises:
    _require_drop(weight_drop(Mass64(5, KILOGRAM64)), 5.25, 4.6)
    _require_drop(weight_drop(Mass64(40, KILOGRAM64)), 15.75, 13.8)
    var step = Mass64(2.299, GRAM64)
    _require_drop(sodium_drop(step, True), 6.5, 3)
    _require_drop(sodium_drop(step, False), 2.3, 0.8)
    _require_drop(potassium_drop(Mass64(1.17295, GRAM64), True), 5.32, 3.1)
    _require_drop(potassium_drop(Mass64(0.586475, GRAM64), True), 2.66, 1.55)
    _require_drop(potassium_drop(Mass64(3, GRAM64), True), 5.32, 3.1)
    _require_drop(potassium_drop(Mass64(3, GRAM64), False), 0, 0)
    _require_drop(dash_drop(MEAN_DASH_SCORE, 9), 3.2, 2.5)
    _require_drop(dash_drop(0, 9), 3.2, 2.5)
    _require_drop(dash_drop(4, 4), 0, 0)
    _require_drop(training_drop(AEROBIC_TRAINING), 4.49, 2.53)
    _require_drop(training_drop(STRENGTH_TRAINING), 4.55, 3.04)
    _require_drop(training_drop(MIXED_TRAINING), 6.04, 2.54)
    _require_drop(training_drop(INTERVAL_TRAINING), 4.08, 2.5)
    _require_drop(training_drop(HOLD_TRAINING), 8.24, 4)
    for row in [
        (0.0, 0.0, 0.0),
        (2.0, 0.0, 0.0),
        (2.5, 0.59, 0.545),
        (3.0, 1.18, 1.09),
        (4.5, 3.0, 1.88),
        (5.25, 4.25, 2.925),
        (6.0, 5.5, 3.97),
        (12.0, 5.5, 3.97),
    ]:
        _require_drop(
            alcohol_drop(Mass64(DRINK.value * row[0])), row[1], row[2]
        )


def test_changes_together_stop_at_the_trial_of_all() raises:
    var nothing: List[PressureDrop] = []
    _require_drop(together(nothing), 0, 0)
    var one = weight_drop(Mass64(2, KILOGRAM64))
    _require_drop(together([one]), 2.1, 1.84)
    var two = sodium_drop(Mass64(2.299, GRAM64), True)
    _require_drop(together([one, two]), 8.6, 4.84)
    var three = training_drop(HOLD_TRAINING)
    _require_drop(together([one, two, three]), 12.7, 6.1)


def test_drops_refuse_what_is_out_of_range() raises:
    for bad in [-1.0, nan[DType.float64](), inf[DType.float64]()]:
        var mass = Mass64(bad)
        with assert_raises(contains="loss of weight"):
            _ = weight_drop(mass)
        with assert_raises(contains="cut of sodium"):
            _ = sodium_drop(mass, True)
        with assert_raises(contains="rise of potassium"):
            _ = potassium_drop(mass, True)
        with assert_raises(contains="alcohol of a day"):
            _ = alcohol_drop(mass)
    for bad in [(-1.0, 3.0), (5.0, 4.0), (5.0, 9.5)]:
        with assert_raises(contains="DASH scores"):
            _ = dash_drop(bad[0], bad[1])
    for bad in [-1, TRAININGS]:
        with assert_raises(contains="5 kinds"):
            _ = training_drop(Training(bad))


def _diet(scale: Float64 = 1) raises -> DashIntake:
    """Return the 2100 kcal of the trial, with the lower sodium."""
    var energy = 2100.0

    def percent(share: Float64, density: Float64) {imm} -> Mass64:
        return Mass64(share / 100 * energy / density, GRAM64)

    return DashIntake(
        Energy64(energy * scale * 4.184, KILOJOULE64),
        percent(5.99, 9),
        percent(26.9, 9),
        percent(18.1, 4),
        Mass64(0.149, GRAM64),
        Mass64(31.1, GRAM64),
        Mass64(0.5, GRAM64),
        Mass64(1.24, GRAM64),
        Mass64(4.7, GRAM64),
        Mass64(2.4, GRAM64),
    )


def test_the_dash_diet_has_the_full_score() raises:
    assert_equal(dash_score(_diet()), 9)
    assert_equal(len(dash_parts(_diet())), DASH_PARTS)
    assert_true(MEAN_DASH_SCORE < DASH_ACCORD)
    # Each nutrient at its intermediate target gives half a point.
    for part in dash_parts(_diet()):
        var one = part
        assert_equal(one.points(), 1)
        one.amount = one.middle
        assert_equal(one.points(), 0.5)
        one.amount = one.middle * (0.99 if one.wants_more() else 1.01)
        assert_equal(one.points(), 0)


def test_a_dash_score_has_percent_and_density() raises:
    # The same nutrients in a third more energy: fats pass, minerals do not.
    var parts = dash_parts(_diet(1.4))
    assert_almost_equal(parts[0].amount, 5.99 / 1.4, atol=1e-9)
    assert_equal(parts[0].points(), 1)
    assert_equal(parts[2].points(), 0)
    assert_almost_equal(parts[7].amount, 4700 / 2.1 / 1.4, atol=1e-9)
    assert_equal(parts[7].points(), 0.5)
    assert_equal(parts[7].unit, "mg/1000 kcal")
    var bad = _diet()
    bad.fiber = Mass64(-1)
    with assert_raises(contains="not negative"):
        _ = dash_score(bad)
    for energy in [0.0, nan[DType.float64]()]:
        bad.energy = Energy64(energy)
        with assert_raises(contains="with energy"):
            _ = dash_parts(bad)


def test_risks_are_those_of_the_calculator() raises:
    var woman = _person(
        FEMALE,
        33.94837059452007,
        130,
        20,
        199.99999,
        18.5001,
        139,
        diabetes=False,
        pressure_drug=False,
    )
    _require_risk(woman, ANY_HEART_EVENT, TEN_YEARS, 9.7)
    _require_risk(woman, ANY_HEART_EVENT, THIRTY_YEARS, 45.1)
    _require_risk(woman, ATTACK_OR_STROKE, TEN_YEARS, 7.6)
    _require_risk(woman, ATTACK_OR_STROKE, THIRTY_YEARS, 34.6)
    _require_risk(woman, HEART_FAILURE, TEN_YEARS, 2.7)
    _require_risk(woman, HEART_FAILURE, THIRTY_YEARS, 15.8)
    var first = _person(FEMALE)
    _require_risk(first, ANY_HEART_EVENT, TEN_YEARS, 7.9)
    _require_risk(first, ANY_HEART_EVENT, THIRTY_YEARS, 38.9)
    _require_risk(first, ATTACK_OR_STROKE, TEN_YEARS, 4.7)
    _require_risk(first, ATTACK_OR_STROKE, THIRTY_YEARS, 23.4)
    assert_almost_equal(
        heart_risk(first, HEART_FAILURE, TEN_YEARS),
        0.043114057073104215,
        atol=1e-14,
    )
    _require_risk(first, HEART_FAILURE, THIRTY_YEARS, 26.0)
    var man = _person(MALE)
    _require_risk(man, ANY_HEART_EVENT, TEN_YEARS, 8.1)
    _require_risk(man, ANY_HEART_EVENT, THIRTY_YEARS, 37.7)
    _require_risk(man, ATTACK_OR_STROKE, THIRTY_YEARS, 23.7)
    _require_risk(man, HEART_FAILURE, THIRTY_YEARS, 23.5)
    var old = _person(
        MALE, 68, 300, 85, 150, 35, 65, diabetes=False, pressure_drug=False
    )
    _require_risk(old, ANY_HEART_EVENT, TEN_YEARS, 18.2)
    _require_risk(old, ATTACK_OR_STROKE, TEN_YEARS, 12.9)
    _require_risk(old, HEART_FAILURE, TEN_YEARS, 13.1)
    assert_equal(DRUG_RISK, 0.075)


def test_a_lower_pressure_lowers_every_risk() raises:
    for sex in [FEMALE, MALE]:
        for e in range(HEART_EVENTS):
            for s in range(RISK_SPANS):
                var high = heart_risk(
                    _person(sex, systolic=150), HeartEvent(e), RiskSpan(s)
                )
                var low = heart_risk(
                    _person(sex, systolic=130), HeartEvent(e), RiskSpan(s)
                )
                assert_true(0 < low < high < 1)


def test_risks_refuse_what_is_out_of_range() raises:
    with assert_raises(contains="valid sex"):
        _ = _person(Sex(7))
    for bad in [29.0, 80.0, nan[DType.float64]()]:
        with assert_raises(contains="an age"):
            _ = _person(MALE, bad)
    with assert_raises(contains="total cholesterol"):
        _ = _person(MALE, cholesterol=129)
    with assert_raises(contains="HDL"):
        _ = _person(MALE, hdl=101)
    with assert_raises(contains="systolic"):
        _ = _person(MALE, systolic=89)
    with assert_raises(contains="body mass"):
        _ = _person(MALE, body_mass_index=40)
    with assert_raises(contains="filtration"):
        _ = _person(MALE, filtration=14)
    with assert_raises(contains="3 events"):
        _ = heart_risk(_person(MALE), HeartEvent(HEART_EVENTS), TEN_YEARS)
    with assert_raises(contains="10 or 30"):
        _ = heart_risk(_person(MALE), ANY_HEART_EVENT, RiskSpan(-1))
    with assert_raises(contains="below 60"):
        _ = heart_risk(_person(MALE, 60), ANY_HEART_EVENT, THIRTY_YEARS)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
