# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The energy, the food log, the habits and the advice of health records.

`assets/health/health_expected.txt` holds the answers of pandas 3.1.2 and
scipy 1.18.1 for the synthetic export beside it. See
`assets/health/make_health.py`.
"""

from extensions.health.advice import Advice, advise, combined_gain
from extensions.health.apple_export import read_health_export
from extensions.health.daily import DayValues, daily_means
from extensions.health.energy import (
    KILOGRAM_PER_WEEK,
    WeightTrend,
    body_mass_index,
    goal_intake,
    intake_from_weight,
    measured_adult,
    measured_needs,
    weight_trend,
)
from extensions.health.food_log import (
    full_log_days,
    logged_intakes,
    micronutrient_signal,
)
from extensions.health.habits import (
    EXERCISE,
    HABITS,
    Habit,
    Habits,
    SLEEP_REGULARITY,
    SLEEP_TIME,
    STEP_COUNT,
    habit_facts,
    habit_hazard,
    habits_of,
)
from extensions.health.heart import HeartReserve
from extensions.health.instant import Day, Instant, calendar_day
from extensions.health.records import HealthData, Sample
from extensions.health.signals import (
    BODY_MASS,
    EATEN_ENERGY,
    EATEN_IRON,
    EXERCISE_TIME,
    STEPS,
    signal_facts,
)
from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.body_weight import (
    Adult,
    EnergyRate64,
    KILOCALORIE_PER_DAY,
    balance_energy,
    fat_mass,
    simulate_weight,
)
from extensions.nutrition.foods import (
    GRAM64,
    KILOJOULE64,
    feasible_diet,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import ChangeModel, diet_hazard
from extensions.nutrition.plate import (
    LONGEST_LIFE,
    long_life_foods,
    plan_plate,
)
from extensions.nutrition.requirements import (
    MICRONUTRIENTS,
    Micronutrient,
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
    Frequency64,
    Length64,
    Mass64,
    MassFlowRate64,
    PER_MINUTE64,
    WEEK64,
    YEAR64,
)

comptime SAMPLE = "assets/health/export.xml"


def _kcal(value: Float64) -> EnergyRate64:
    """Return an energy in kilocalories for each day."""
    return EnergyRate64(value, KILOCALORIE_PER_DAY)


def _years(value: Float64) -> Duration64:
    """Return some years."""
    return Duration64(value, YEAR64)


def _man() raises -> Adult:
    """Return a man of 40 years with 500 kcal of active energy."""
    return measured_adult(
        MALE, _years(40), Length64(1.78), Mass64(90), _kcal(500)
    )


def _expected(name: String) raises -> List[String]:
    """Return the parts of the line with a name."""
    var text = open("assets/health/health_expected.txt", "r").read()
    for line in text.splitlines():
        if String(line).startswith(name + " "):
            var out = List[String]()
            for part in String(line).removeprefix(name + " ").split(" "):
                out.append(String(part))
            return out^
    raise Error("There is no line ", name)


def test_measured_adult() raises:
    var man = _man()
    # The rest of 1819.85 kcal and the 500 are nine tenths of the day.
    assert_almost_equal(
        balance_energy(man).to(KILOCALORIE_PER_DAY),
        (1819.8 + 500) / 0.9,
        atol=0.01,
    )
    # The level stays in the range of the model.
    var still = measured_adult(
        FEMALE, _years(70), Length64(1.6), Mass64(60), _kcal(0)
    )
    assert_equal(still.activity, 1.2)
    var racer = measured_adult(
        FEMALE, _years(30), Length64(1.6), Mass64(60), _kcal(5000)
    )
    assert_equal(racer.activity, 2.6)
    for bad in [-1.0, inf[DType.float64]()]:
        with assert_raises(contains="active energy"):
            _ = measured_adult(
                MALE, _years(40), Length64(1.78), Mass64(90), _kcal(bad)
            )
    with assert_raises(contains="valid sex"):
        _ = measured_adult(
            Sex(9), _years(40), Length64(1.78), Mass64(90), _kcal(0)
        )


def test_trend_against_scipy() raises:
    var data = read_health_export(SAMPLE, [BODY_MASS])
    var weights = daily_means(data, BODY_MASS)
    var last = weights.days[len(weights.days) - 1]
    var trend = weight_trend(weights, weights.days[0], last).value()
    var want = _expected("trend")
    var day = Duration64(1, DAY64).value
    assert_almost_equal(trend.rate.value * day, atof(want[0]), rtol=1e-9)
    assert_almost_equal(trend.low.value * day, atof(want[1]), rtol=1e-7)
    assert_almost_equal(trend.high.value * day, atof(want[2]), rtol=1e-7)
    assert_almost_equal(trend.weight.value, atof(want[3]), rtol=1e-12)
    # The generator takes 60 g off each day.
    assert_true(trend.low.value * day < -0.06 < trend.high.value * day)
    assert_equal(trend.days, 27)
    # A short time has too few weights.
    assert_false(Bool(weight_trend(weights, last, last.plus(3))))
    assert_false(Bool(weight_trend(DayValues(), last, last.plus(3))))
    with assert_raises(contains="days in order"):
        _ = weight_trend(weights, last, weights.days[0])
    with assert_raises(contains="3 days or more"):
        _ = weight_trend(weights, last, last, 2)


def test_intake_from_weight() raises:
    # The model of the body weight knows what its person eats.
    var man = _man()
    var now = balance_energy(man).to(KILOCALORIE_PER_DAY)
    for change in [-500.0, 300.0]:
        var history = simulate_weight(
            man,
            _kcal(change),
            0.5,
            0.5,
            Mass64(0),
            Duration64(1, DAY64),
            Duration64(100, DAY64),
        )
        var weights = DayValues()
        for k in range(len(history.times)):
            weights.days.append(Day(k))
            weights.values.append(history.weight(k).value)
        var trend = weight_trend(weights, Day(72), Day(100)).value()
        var person = Adult(
            MALE, man.age, man.height, trend.weight, man.activity
        )
        var found = intake_from_weight(person, trend, fat_mass(person))
        var intake = found.energy.to(KILOCALORIE_PER_DAY)
        assert_almost_equal(intake, now + change, atol=90)
        assert_true(found.low.to(KILOCALORIE_PER_DAY) < now + change)
        assert_true(found.high.to(KILOCALORIE_PER_DAY) > now + change)
        # With no error of the energy, only that of the line is left.
        var narrow = intake_from_weight(person, trend, fat_mass(person), 0)
        assert_true(narrow.high.value - narrow.low.value < _kcal(60).value)
    # A very fast loss does not give a negative intake.
    var fall = WeightTrend(
        Mass64(90),
        MassFlowRate64(-10, KILOGRAM_PER_WEEK),
        MassFlowRate64(-10, KILOGRAM_PER_WEEK),
        MassFlowRate64(-10, KILOGRAM_PER_WEEK),
        9,
    )
    var none = intake_from_weight(man, fall, Mass64(24))
    assert_equal(none.energy.value, 0)
    assert_equal(none.low.value, 0)
    assert_equal(none.high.value, 0)
    for bad in [-0.1, 1.1]:
        with assert_raises(contains="from 0 to 1"):
            _ = intake_from_weight(man, fall, Mass64(24), bad)
    with assert_raises(contains="fat mass"):
        _ = intake_from_weight(man, fall, Mass64(0))


def test_goal_intake() raises:
    var man = _man()
    var half = Duration64(26, WEEK64)
    var eat = goal_intake(man, Mass64(82), half)
    var change = eat.value - balance_energy(man).value
    var history = simulate_weight(
        man,
        EnergyRate64(change),
        0.5,
        0.5,
        Mass64(0),
        Duration64(1, DAY64),
        half,
    )
    assert_almost_equal(
        history.weight(len(history.times) - 1).value, 82, atol=1e-3
    )
    # The old rule of 7700 kcal for each kilogram promises too much.
    assert_true(-change > _kcal(7700.0 * 8 / 182).value * 1.3)
    # To stay, eat what the body uses.
    assert_almost_equal(
        goal_intake(man, Mass64(90), half).value,
        balance_energy(man).value,
        rtol=1e-4,
    )
    with assert_raises(contains="less than 1000"):
        _ = goal_intake(man, Mass64(70), Duration64(5, WEEK64))
    with assert_raises(contains="more than 8000"):
        _ = goal_intake(man, Mass64(200), Duration64(5, WEEK64))
    with assert_raises(contains="underweight"):
        _ = goal_intake(man, Mass64(58), half)
    with assert_raises(contains="a week or more"):
        _ = goal_intake(man, Mass64(82), Duration64(1, DAY64))
    with assert_raises(contains="5 years"):
        _ = goal_intake(man, Mass64(82), _years(6))


def test_body_mass_index() raises:
    assert_almost_equal(body_mass_index(Mass64(81), Length64(1.8)), 25)
    for bad in [0.0, inf[DType.float64]()]:
        with assert_raises(contains="body weight"):
            _ = body_mass_index(Mass64(bad), Length64(1.8))
        with assert_raises(contains="height"):
            _ = body_mass_index(Mass64(81), Length64(bad))


def test_measured_needs() raises:
    var man = _man()
    var needs = measured_needs(man, balance_energy(man), Mass64(1))
    assert_almost_equal(needs.energy.to(KILOJOULE64) / 4.184, 2577.6, atol=0.1)
    assert_almost_equal(needs.amino_acids.to(GRAM64), 72)
    assert_almost_equal(needs.water.value, 4.7)
    assert_almost_equal(needs.iron.to(GRAM64) * 1000, 8)
    # A woman needs more iron, until the age of 50.
    var woman = Adult(FEMALE, _years(30), Length64(1.65), Mass64(60), 1.5)
    assert_almost_equal(
        measured_needs(woman, balance_energy(woman)).iron.to(GRAM64), 18e-3
    )
    var older = Adult(FEMALE, _years(60), Length64(1.65), Mass64(60), 1.5)
    assert_almost_equal(
        measured_needs(older, balance_energy(older)).iron.to(GRAM64), 8e-3
    )
    # The needs of a watch go to the plate of the nutrition package.
    var plate = plan_plate(needs, long_life_foods(), LONGEST_LIFE)
    assert_almost_equal(
        plate.brings().energy.value, needs.energy.value, rtol=1e-6
    )
    for bad in [0.0, inf[DType.float64]()]:
        with assert_raises(contains="energy of a day"):
            _ = measured_needs(man, _kcal(bad))
    for bad in [-1.0, 21.0]:
        with assert_raises(contains="sweat"):
            _ = measured_needs(man, balance_energy(man), Mass64(bad))


def test_food_log_against_pandas() raises:
    var data = read_health_export(SAMPLE)
    var order = data.source_order()
    var first = calendar_day(2026, 2, 9)
    var last = calendar_day(2026, 3, 15)
    var full = full_log_days(data, order, first, last)
    assert_equal(len(full.days), 12)
    var found = logged_intakes(data, order, _man(), full)
    # The log has 7 nutrients of the 26, in the order of the needs.
    var names: List[String] = [
        "Protein",
        "Carbohydrates",
        "Iron",
        "Fiber",
        "Sodium",
        "VitaminC",
        "VitaminD",
    ]
    assert_equal(len(found), 7)
    for k in range(7):
        var want = _expected(String("food ", names[k]))
        assert_almost_equal(found[k].amount, atof(want[0]), rtol=1e-9)
        assert_equal(found[k].days, Int(want[1]))
    assert_equal(found[0].name, "protein")
    assert_equal(found[0].unit, "g")
    assert_almost_equal(found[0].least, 72)
    assert_false(found[0].is_short() or found[0].is_over())
    assert_equal(found[3].name, "fiber")
    assert_true(found[3].is_short())
    assert_equal(found[4].name, "sodium")
    assert_true(found[4].is_over())
    assert_true(found[6].is_short())


def test_short_food_logs() raises:
    var data = HealthData()
    var app = data.add_source("Food", False)
    for day in range(5):
        var noon = Instant(day * 86400 + 43200, 0)
        var energy = 500.0 if day == 2 else 2000.0
        data.add_sample(EATEN_ENERGY, Sample(noon, Duration64(0), energy, app))
        if day != 1:
            data.add_sample(EATEN_IRON, Sample(noon, Duration64(0), 7, app))
    var full = full_log_days(data, [app], Day(0), Day(3))
    # Day 2 is not a full log, and day 4 is outside.
    assert_equal(len(full.days), 3)
    assert_equal(len(logged_intakes(data, [app], _man(), full)), 0)
    var iron = logged_intakes(data, [app], _man(), full, 2)
    assert_equal(len(iron), 1)
    assert_equal(iron[0].days, 2)
    assert_equal(iron[0].amount, 7)
    assert_equal(
        len(full_log_days(data, [app], Day(0), Day(3), _kcal(400)).days), 4
    )
    assert_equal(len(full_log_days(HealthData(), [], Day(0), Day(3)).days), 0)
    with assert_raises(contains="days in order"):
        _ = full_log_days(data, [app], Day(3), Day(0))
    with assert_raises(contains="one day or more"):
        _ = logged_intakes(data, [app], _man(), full, 0)


def test_micronutrient_signals() raises:
    var count = 0
    for k in range(MICRONUTRIENTS):
        var signal = micronutrient_signal(Micronutrient(k))
        if not signal:
            continue
        count += 1
        # HealthKit writes the letters of a microgram in another way.
        assert_equal(
            signal_facts(signal.value()).unit.replace("mcg", "µg"),
            requirement(Micronutrient(k)).unit,
        )
        var name = signal_facts(signal.value()).name
        if k < 23:
            assert_true(requirement(Micronutrient(k)).name.startswith(name))
    assert_equal(count, 23)
    with assert_raises():
        _ = micronutrient_signal(Micronutrient(MICRONUTRIENTS))


def test_habit_hazards() raises:
    var age = _years(45)
    # The groups of the studies, and the middle of two of them.
    var groups = [
        (STEP_COUNT, 2000.0, 1.0, 1.0, 1.0),
        (STEP_COUNT, 5801.0, 0.60, 0.51, 0.71),
        (STEP_COUNT, 6821.5, 0.575, 0.50, 0.665),
        (EXERCISE, 0.0, 1.0, 1.0, 1.0),
        (EXERCISE, 150.0, 0.745, 0.725, 0.76),
        (EXERCISE, 2000.0, 0.61, 0.59, 0.62),
        (SLEEP_TIME, 4.0, 1.0, 1.0, 1.0),
        (SLEEP_TIME, 7.28, 0.84, 0.71, 0.99),
        (SLEEP_TIME, 9.0, 0.84, 0.71, 0.99),
        (SLEEP_REGULARITY, -20.0, 1.0, 1.0, 1.0),
        (SLEEP_REGULARITY, 80.99, 0.78, 0.66, 0.92),
        (SLEEP_REGULARITY, 100.0, 0.74, 0.62, 0.89),
    ]
    for one in groups:
        var found = habit_hazard(one[0], one[1], age)
        assert_almost_equal(found.ratio, one[2], atol=1e-12)
        assert_almost_equal(found.low, one[3], atol=1e-12)
        assert_almost_equal(found.high, one[4], atol=1e-12)
    # More steps add nothing above the goal, which is lower from 60.
    assert_equal(
        habit_hazard(STEP_COUNT, 20000, age).ratio,
        habit_hazard(STEP_COUNT, 10000, age).ratio,
    )
    assert_true(
        habit_hazard(STEP_COUNT, 20000, _years(60)).ratio
        > habit_hazard(STEP_COUNT, 20000, age).ratio
    )
    assert_equal(habit_facts(STEP_COUNT, _years(60)).goal, 8000)
    for bad in [
        (STEP_COUNT, -1.0),
        (STEP_COUNT, inf[DType.float64]()),
        (EXERCISE, nan[DType.float64]()),
        (SLEEP_TIME, 25.0),
        (SLEEP_REGULARITY, -101.0),
        (SLEEP_REGULARITY, 101.0),
    ]:
        with assert_raises():
            _ = habit_hazard(bad[0], bad[1], age)
    for bad in [17.0, 101.0]:
        with assert_raises(contains="from 18 to 100"):
            _ = habit_hazard(STEP_COUNT, 5000, _years(bad))
    for bad in [-1, HABITS]:
        with assert_raises(contains="4 habits"):
            _ = habit_facts(Habit(bad), age)
    for k in range(HABITS):
        var facts = habit_facts(Habit(k), age)
        assert_true(facts.name != "" and facts.source != "")
        # No value has a lower hazard than the goal.
        var best = habit_hazard(Habit(k), facts.goal, age).ratio
        assert_true(habit_hazard(Habit(k), 0, age).ratio > best)


def test_habits() raises:
    var habits = Habits()
    assert_false(Bool(habits.value(STEP_COUNT)))
    habits.set_value(STEP_COUNT, 6000)
    habits.set_value(SLEEP_TIME, 8)
    var goals = habits.toward_goals(_years(45))
    assert_equal(goals.value(STEP_COUNT).value(), 10000)
    # A habit past its goal stays.
    assert_equal(goals.value(SLEEP_TIME).value(), 8)
    assert_false(Bool(goals.value(EXERCISE)))
    assert_equal(
        habits.toward_goals(_years(45), 0.25).value(STEP_COUNT).value(), 7000
    )
    for bad in [-0.1, 1.1]:
        with assert_raises(contains="share of the way"):
            _ = habits.toward_goals(_years(45), bad)
    with assert_raises(contains="4 habits"):
        habits.set_value(Habit(4), 1)
    with assert_raises(contains="4 habits"):
        _ = habits.value(Habit(-1))
    with assert_raises(contains="out of range"):
        habits.set_value(EXERCISE, -5)


def test_habits_of_records() raises:
    var data = read_health_export(SAMPLE)
    var order = data.source_order()
    var last = calendar_day(2026, 3, 15)
    var habits = habits_of(data, order, last)
    assert_true(4000 < habits.value(STEP_COUNT).value() < 12000)
    assert_true(5 < habits.value(SLEEP_TIME).value() < 8)
    assert_true(70 < habits.value(SLEEP_REGULARITY).value() < 90)
    var easy = habits.value(EXERCISE).value()
    assert_true(100 < easy < 250)
    # With the heart rate, the hard minutes of 8 runs count twice. The runs
    # have about 28 such minutes each.
    var reserve = HeartReserve(
        Frequency64(58, PER_MINUTE64), Frequency64(178, PER_MINUTE64)
    )
    var hard = habits_of(data, order, last, 28, reserve)
    var more = (hard.value(EXERCISE).value() - easy) * 4
    assert_almost_equal(more, 8 * 29, atol=25)
    with assert_raises(contains="7 days"):
        _ = habits_of(data, order, last, 6)


def test_habits_of_few_records() raises:
    var nothing = habits_of(HealthData(), [], Day(100))
    for k in range(HABITS):
        assert_false(Bool(nothing.value(Habit(k))))
    # A phone alone has steps and no exercise.
    var data = HealthData()
    var phone = data.add_source("Phone", False)
    for day in range(10):
        data.add_sample(
            STEPS,
            Sample(Instant(day * 86400, 0), Duration64(600), 3000, phone),
        )
    var steps = habits_of(data, [phone], Day(6), 7)
    assert_equal(steps.value(STEP_COUNT).value(), 3000)
    assert_false(Bool(steps.value(EXERCISE)))
    # A week with no exercise is 0, when other weeks have some.
    data.add_sample(
        EXERCISE_TIME,
        Sample(Instant(9 * 86400, 0), Duration64(1200), 20, phone),
    )
    assert_equal(habits_of(data, [phone], Day(6), 7).value(EXERCISE).value(), 0)
    assert_almost_equal(
        habits_of(data, [phone], Day(9), 10).value(EXERCISE).value(), 14
    )
    # No workout has a heart rate to look at.
    var reserve = HeartReserve(
        Frequency64(60, PER_MINUTE64), Frequency64(180, PER_MINUTE64)
    )
    assert_almost_equal(
        habits_of(data, [phone], Day(9), 10, reserve).value(EXERCISE).value(),
        14,
    )


def _habits() raises -> Habits:
    """Return the habits of a person who sits a lot."""
    var habits = Habits()
    habits.set_value(STEP_COUNT, 5200)
    habits.set_value(EXERCISE, 90)
    habits.set_value(SLEEP_TIME, 6.4)
    habits.set_value(SLEEP_REGULARITY, 72)
    return habits^


def _gain(list: List[Advice], name: String) raises -> Float64:
    """Return the years of a change."""
    for one in list:
        if one.name == name:
            return one.life.gain.to(YEAR64)
    raise Error("There is no advice on ", name)


def test_advice() raises:
    var table = us_life_table(MALE)
    var habits = _habits()
    var goals = habits.toward_goals(_years(40))
    var before = typical_western_diet()
    var after = feasible_diet()
    var model = ChangeModel()
    var list = advise(table, 40, habits, goals, before, after, model, 40, 7)
    assert_equal(list[0].name, "steps")
    assert_equal(list[0].unit, "steps/day")
    assert_equal(list[0].now, 5200)
    assert_equal(list[0].goal, 10000)
    for k in range(1, len(list)):
        assert_true(list[k].life.gain.value <= list[k - 1].life.gain.value)
        assert_true(list[k].ratio < 1)
        assert_true(list[k].life.low.value <= list[k].life.high.value)
    # The habits and the foods share the scale of the life table.
    var steps = habit_hazard(STEP_COUNT, 10000, _years(40)).ratio
    steps /= habit_hazard(STEP_COUNT, 5200, _years(40)).ratio
    assert_almost_equal(list[0].ratio, steps, rtol=1e-12)
    assert_almost_equal(
        _gain(list, "steps"),
        (
            table.changed_expectancy(40, steps, model.delay, model.end)
            - table.expectancy(40, model.end)
        ).to(YEAR64),
        rtol=1e-12,
    )
    # White meat and oils do not change, and habits at the goal are left out.
    with assert_raises(contains="no advice"):
        _ = _gain(list, "white meat")
    var kept = advise(table, 40, goals, goals, before, before, model, 2, 7)
    assert_equal(len(kept), 0)
    # A habit that is known on one side only is left out.
    var unknown = Habits()
    assert_equal(
        len(advise(table, 40, habits, unknown, before, before, model, 2, 7)), 0
    )
    assert_equal(
        len(advise(table, 40, unknown, goals, before, before, model, 2, 7)), 0
    )
    with assert_raises(contains="from 18 to 100"):
        _ = advise(table, 17, habits, goals, before, after, model, 2, 7)
    with assert_raises(contains="draws"):
        _ = advise(table, 40, habits, goals, before, after, model, 1, 7)


def test_combined_gain() raises:
    var table = us_life_table(FEMALE)
    var habits = _habits()
    var goals = habits.toward_goals(_years(40))
    var before = typical_western_diet()
    var after = optimal_diet()
    var model = ChangeModel()

    def years(now: Habits, goal: Habits) raises {imm} -> Float64:
        var life = combined_gain(
            table, 40, now, goal, before, after, model, 20, 7
        )
        assert_true(life.low.value <= life.gain.value <= life.high.value)
        return life.gain.to(YEAR64)

    def expected(ratio: Float64) raises {imm} -> Float64:
        return (
            table.changed_expectancy(40, ratio, model.delay, model.end)
            - table.expectancy(40, model.end)
        ).to(YEAR64)

    def change(habit: Habit, now: Habits) raises {imm} -> Float64:
        return (
            habit_hazard(habit, goals.value(habit).value(), _years(40)).ratio
            / habit_hazard(habit, now.value(habit).value(), _years(40)).ratio
        )

    var diet = diet_hazard(before, after)
    var sleep = change(SLEEP_TIME, habits) * change(SLEEP_REGULARITY, habits)
    var steps = change(STEP_COUNT, habits)
    # The steps are stronger here, so the exercise adds nothing.
    assert_true(steps < change(EXERCISE, habits))
    assert_almost_equal(
        years(habits, goals), expected(diet * sleep * steps), rtol=1e-12
    )
    # Now the exercise is stronger.
    var lazy = habits.copy()
    lazy.set_value(EXERCISE, 0)
    lazy.set_value(STEP_COUNT, 9000)
    assert_almost_equal(
        years(lazy, goals),
        expected(diet * sleep * change(EXERCISE, lazy)),
        rtol=1e-12,
    )
    # One of the two alone, and none of them.
    var few = Habits()
    few.set_value(EXERCISE, 90)
    assert_almost_equal(
        years(few, goals), expected(diet * change(EXERCISE, few)), rtol=1e-12
    )
    assert_almost_equal(years(Habits(), goals), expected(diet), rtol=1e-12)
    assert_almost_equal(years(habits, Habits()), expected(diet), rtol=1e-12)
    # The product is at the strong end of 0.36 (0.26 to 0.50), which a study
    # of 59,078 adults with a device saw for all three together.
    var none = habit_hazard(EXERCISE, 625, _years(40)).ratio
    none *= habit_hazard(SLEEP_TIME, 7.28, _years(40)).ratio
    none *= diet_hazard(before, feasible_diet())
    assert_almost_equal(none, 0.262, atol=0.001)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
