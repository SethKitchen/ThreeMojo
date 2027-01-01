# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The days, the nights and the heart rate zones of health records.

`assets/health/health_expected.txt` holds the answers of pandas 3.1.2 and
scipy 1.18.1 for the synthetic export beside it. See
`assets/health/make_health.py`.
"""

from extensions.health.apple_export import read_health_export
from extensions.health.daily import (
    DayValues,
    daily_means,
    daily_totals,
    middle_value,
    unusual_days,
)
from extensions.health.heart import (
    HEART_ZONES,
    HeartReserve,
    HeartZone,
    LIGHT,
    METABOLIC_EQUIVALENT,
    ML_PER_KG_MINUTE,
    MODERATE,
    NEAR_MAXIMAL,
    OxygenUptake64,
    VERY_LIGHT,
    VIGOROUS,
    fitness_hazard,
    fitness_percentile,
    load_ratio,
    maximal_heart_rate,
    moderate_time,
    resting_rate_hazard,
    training_impulse,
    zone_times,
)
from extensions.health.instant import Day, Instant
from extensions.health.records import (
    ASLEEP,
    AWAKE,
    DEEP_SLEEP,
    HealthData,
    IN_BED,
    REM_SLEEP,
    Sample,
    SleepSpan,
    SleepStage,
)
from extensions.health.signals import (
    ACTIVE_ENERGY,
    EXERCISE_TIME,
    HEART_RATE,
    HEART_RATE_VARIABILITY,
    RESTING_HEART_RATE,
    STEPS,
    Signal,
)
from extensions.health.sleep import (
    HOUR64,
    Night,
    mean_sleep,
    nights,
    sleep_regularity,
)
from extensions.humanoid.sex import FEMALE, MALE, Sex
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
    MINUTE64,
    PER_MINUTE64,
    YEAR64,
)

comptime SAMPLE = "assets/health/export.xml"
comptime CLOSE = 1e-9


def _expected(name: String) raises -> List[List[Float64]]:
    """Return the numbers of the lines with a name."""
    var text = open("assets/health/health_expected.txt", "r").read()
    var out = List[List[Float64]]()
    for line in text.splitlines():
        if not String(line).startswith(name + " "):
            continue
        var numbers = List[Float64]()
        for part in String(line).removeprefix(name + " ").split(" "):
            numbers.append(atof(part))
        out.append(numbers^)
    return out^


def _check_days(found: DayValues, want: List[List[Float64]]) raises:
    """Check the number of each day."""
    assert_equal(len(found.days), len(want))
    for k in range(len(want)):
        assert_equal(found.days[k].value, Int(want[k][0]))
        assert_almost_equal(found.values[k], want[k][1], rtol=CLOSE)


def test_totals_against_pandas() raises:
    var data = read_health_export(SAMPLE)
    var order = data.source_order()
    _check_days(daily_totals(data, STEPS, order), _expected("total StepCount"))
    _check_days(
        daily_totals(data, ACTIVE_ENERGY, order),
        _expected("total ActiveEnergyBurned"),
    )
    _check_days(
        daily_totals(data, EXERCISE_TIME, order),
        _expected("total AppleExerciseTime"),
    )
    # The plain sum counts many steps twice.
    var once = daily_totals(data, STEPS, order)
    var plain = _expected("plain")
    assert_true(plain[0][1] > 1.3 * once.values[0])


def test_means_against_pandas() raises:
    var data = read_health_export(SAMPLE)
    var resting = daily_means(data, RESTING_HEART_RATE)
    _check_days(resting, _expected("mean RestingHeartRate"))
    _check_days(
        daily_means(data, HEART_RATE_VARIABILITY),
        _expected("mean HeartRateVariabilitySDNN"),
    )
    # The export has one day of illness.
    var odd = unusual_days(resting)
    var want = _expected("unusual")
    assert_equal(len(odd), 1)
    assert_equal(odd[0].day.value, Int(want[0][0]))
    assert_almost_equal(odd[0].usual, want[0][1], rtol=CLOSE)
    assert_almost_equal(odd[0].score, want[0][2], rtol=CLOSE)
    assert_equal(odd[0].value, 70)


def _data(sources: Int) -> HealthData:
    """Return records with some sources and nothing else."""
    var data = HealthData()
    for k in range(sources):
        _ = data.add_source(String("source ", k), k == 0)
    return data^


def _steps(
    mut data: HealthData, source: Int, start: Int, time: Int, value: Float64
) raises:
    """Add steps."""
    data.add_sample(
        STEPS,
        Sample(Instant(start, 0), Duration64(Float64(time)), value, source),
    )


def test_totals_by_hand() raises:
    var data = _data(3)
    # Two covers that touch, one apart, and one inside another.
    _steps(data, 0, 100, 100, 10)
    _steps(data, 0, 200, 100, 10)
    _steps(data, 0, 220, 20, 1)
    _steps(data, 0, 500, 100, 10)
    # The second source starts before all of them and ends after.
    _steps(data, 1, 0, 1000, 1000)
    # A count at one moment counts when no better source covers it.
    _steps(data, 2, 150, 0, 7)
    _steps(data, 2, 400, 0, 7)
    _steps(data, 2, 1000, 0, 7)
    var best = daily_totals(data, STEPS, [0])
    assert_almost_equal(best.values[0], 31)
    var two = daily_totals(data, STEPS, [0, 1])
    assert_almost_equal(two.values[0], 31 + 700)
    var all = daily_totals(data, STEPS, [0, 1, 2])
    assert_almost_equal(all.values[0], 31 + 700 + 7)
    # Without the second source, the moment between the covers counts.
    assert_almost_equal(daily_totals(data, STEPS, [0, 2]).values[0], 31 + 14)
    assert_equal(len(daily_totals(data, STEPS, []).days), 0)
    assert_equal(len(daily_means(data, HEART_RATE).days), 0)
    with assert_raises(contains="once"):
        _ = daily_totals(data, STEPS, [0, 0])
    for bad in [-1, 3]:
        with assert_raises(contains="not there"):
            _ = daily_totals(data, STEPS, [bad])
    with assert_raises(contains="do not add up"):
        _ = daily_totals(data, HEART_RATE, [0])
    with assert_raises(contains="have no mean"):
        _ = daily_means(data, STEPS)
    with assert_raises(contains="55 signals"):
        _ = daily_totals(data, Signal(99), [0])


def _values(days: List[Int], values: List[Float64]) -> DayValues:
    """Return the numbers of some days."""
    var out = DayValues()
    for k in range(len(days)):
        out.days.append(Day(days[k]))
        out.values.append(values[k])
    return out^


def test_means_of_days() raises:
    var values = _values([1, 2, 4, 9], [10, 20, 60, 100])
    assert_almost_equal(values.mean_between(Day(1), Day(4), 3).value(), 30)
    assert_false(Bool(values.mean_between(Day(1), Day(4))))
    assert_almost_equal(values.mean_between(Day(0), Day(20)).value(), 47.5)
    with assert_raises(contains="days in order"):
        _ = values.mean_between(Day(4), Day(1))
    with assert_raises(contains="one day or more"):
        _ = values.mean_between(Day(1), Day(4), 0)
    assert_equal(middle_value([3, 1, 2]), 2)
    assert_equal(middle_value([4, 1, 2, 3]), 2.5)
    with assert_raises(contains="needs a number"):
        _ = middle_value([])


def test_unusual_days_by_hand() raises:
    var values = _values([1, 2, 3, 4, 5, 6, 40], [50, 52, 51, 49, 50, 20, 90])
    var odd = unusual_days(values, 3, 28, 4)
    # Day 40 has no days before it in the window.
    assert_equal(len(odd), 1)
    assert_equal(odd[0].day.value, 6)
    assert_almost_equal(odd[0].usual, 50)
    assert_almost_equal(odd[0].score, -30 / 1.4826)
    assert_equal(len(unusual_days(DayValues())), 0)
    # Days with no spread tell nothing.
    assert_equal(
        len(unusual_days(_values([1, 2, 3, 4], [5, 5, 5, 9]), 3, 28, 3)), 0
    )
    with assert_raises(contains="above 0"):
        _ = unusual_days(values, 0)
    with assert_raises(contains="above 0"):
        _ = unusual_days(values, 3, 0)
    with assert_raises(contains="above 0"):
        _ = unusual_days(values, 3, 28, 0)


def test_sleep_against_numpy() raises:
    var data = read_health_export(SAMPLE)
    var found = nights(data, data.source_order())
    var asleep = _expected("asleep")
    var deep = _expected("deep")
    assert_equal(len(found), len(asleep))
    for k in range(len(found)):
        assert_equal(found[k].day.value, Int(asleep[k][0]))
        assert_almost_equal(found[k].asleep().to(HOUR64), asleep[k][1])
        assert_almost_equal(found[k].time_in(DEEP_SLEEP).to(HOUR64), deep[k][1])
    assert_almost_equal(
        sleep_regularity(found).value(), _expected("regularity")[0][0]
    )


def _span(
    mut data: HealthData,
    source: Int,
    start: Int,
    time: Int,
    stage: SleepStage,
) raises:
    """Add a span of sleep, in hours from 1970-01-01 18:00."""
    data.add_sleep(
        SleepSpan(
            Instant(64800 + start * 3600, 0),
            Duration64(Float64(time), HOUR64),
            stage,
            source,
        )
    )


def test_nights_by_hand() raises:
    var data = _data(3)
    # The first night: the second source has sleep, the first only a bed.
    _span(data, 0, 3, 9, IN_BED)
    _span(data, 1, 4, 4, ASLEEP)
    _span(data, 1, 7, 2, REM_SLEEP)
    _span(data, 1, 5, 1, DEEP_SLEEP)
    _span(data, 1, 20, 9, ASLEEP)
    _span(data, 1, 10, 1, AWAKE)
    _span(data, 2, 4, 2, ASLEEP)
    # The second night: the first source has sleep too.
    _span(data, 1, 27, 8, ASLEEP)
    _span(data, 0, 28, 7, ASLEEP)
    # A nap with the other source does not take the night from the first.
    _span(data, 1, 40, 1, ASLEEP)
    var found = nights(data, [0, 1])
    assert_equal(len(found), 2)
    assert_equal(found[0].source, 1)
    assert_equal(found[0].day.text(), "1970-01-02")
    # 4 to 9, and 20 to the end of the night at 24. The span inside another
    # counts for nothing, and the next one only from the end of the first.
    assert_almost_equal(found[0].asleep().to(HOUR64), 9)
    assert_equal(len(found[0].rests), 2)
    assert_almost_equal(found[0].time_in(REM_SLEEP).to(HOUR64), 1)
    assert_equal(found[0].time_in(DEEP_SLEEP).value, 0)
    assert_almost_equal(found[0].time_in(AWAKE).to(HOUR64), 1)
    assert_equal(found[1].source, 0)
    assert_almost_equal(found[1].asleep().to(HOUR64), 7)
    # The two nights share the hours from 4 to 9 and 23.
    assert_almost_equal(
        sleep_regularity(found, 1).value(), 100 - 200 * 6.0 / 24
    )
    assert_false(Bool(sleep_regularity(found)))
    with assert_raises(contains="pair of nights"):
        _ = sleep_regularity(found, 0)
    with assert_raises(contains="6 stages"):
        _ = found[0].time_in(SleepStage(6))
    for bad in [-1, 3]:
        with assert_raises(contains="not there"):
            _ = nights(data, [bad])
    var first = Day(1)
    assert_almost_equal(
        mean_sleep(found, first, Day(2), 2).value().to(HOUR64), 8
    )
    assert_almost_equal(
        mean_sleep(found, Day(2), Day(2), 1).value().to(HOUR64), 7
    )
    assert_false(Bool(mean_sleep(found, first, Day(2))))
    with assert_raises(contains="days in order"):
        _ = mean_sleep(found, Day(2), first)
    with assert_raises(contains="one night"):
        _ = mean_sleep(found, first, Day(2), 0)


def test_a_gap_between_nights() raises:
    var apart: List[Night] = [Night(Day(1), 0), Night(Day(3), 0)]
    assert_false(Bool(sleep_regularity(apart, 1)))
    assert_equal(apart[0].asleep().value, 0)


def _per_minute(value: Float64) -> Frequency64:
    """Return a rate in beats in a minute."""
    return Frequency64(value, PER_MINUTE64)


def test_zones_against_numpy() raises:
    var data = read_health_export(SAMPLE)
    var rates = data.sorted_samples(HEART_RATE)
    var reserve = HeartReserve(_per_minute(58), _per_minute(178))
    var want = _expected("zones")
    var impulses = _expected("impulse")
    assert_equal(len(data.workouts), len(want))
    for k in range(len(want)):
        var start = data.workouts[k].start
        var end = data.workouts[k].end
        var times = zone_times(rates, start, end, reserve)
        for zone in range(HEART_ZONES):
            assert_almost_equal(
                times[zone].to(MINUTE64), want[k][1 + zone], atol=1e-9
            )
        assert_almost_equal(
            training_impulse(rates, start, end, reserve, MALE),
            impulses[k][1],
            rtol=CLOSE,
        )


def test_zones_by_hand() raises:
    var reserve = HeartReserve(_per_minute(60), _per_minute(160))
    var want = [VERY_LIGHT, LIGHT, MODERATE, VIGOROUS, NEAR_MAXIMAL]
    var rates: List[Float64] = [89, 91, 101, 121, 151]
    for k in range(5):
        assert_true(reserve.zone(_per_minute(rates[k])) == want[k])
        assert_true(want[k].is_valid())
    for start in [(90.0, LIGHT), (100.0, MODERATE), (120.0, VIGOROUS)]:
        assert_true(reserve.zone(_per_minute(start[0])) == start[1])
    assert_true(reserve.zone(_per_minute(150)) == NEAR_MAXIMAL)
    assert_false(HeartZone(-1).is_valid() or HeartZone(5).is_valid())
    assert_equal(reserve.share(_per_minute(40)), 0)
    assert_equal(reserve.share(_per_minute(200)), 1)
    var samples = List[Sample]()
    for k in range(5):
        # One reading each 30 seconds, and then nothing.
        samples.append(Sample(Instant(30 * k, 0), Duration64(0), rates[k], 0))
    var start = Instant(30, 0)
    var end = Instant(1000, 0)
    var times = zone_times(samples, start, end, reserve)
    assert_equal(times[0].value, 0)
    assert_equal(times[1].value, 30)
    assert_equal(times[3].value, 30)
    # The last reading counts for one minute.
    assert_equal(times[4].value, 60)
    assert_equal(moderate_time(times).value, 30 + 2 * 30 + 2 * 60)
    # The workout can end before the next reading.
    var short = zone_times(samples, start, Instant(50, 0), reserve)
    assert_equal(short[1].value, 20)
    assert_equal(moderate_time(zone_times([], start, end, reserve)).value, 0)
    assert_equal(training_impulse([], start, end, reserve, MALE), 0)
    with assert_raises(contains="5 zones"):
        _ = moderate_time([])
    with assert_raises(contains="before its start"):
        _ = zone_times(samples, end, start, reserve)
    with assert_raises(contains="valid sex"):
        _ = training_impulse(samples, start, end, reserve, Sex(5))
    # An hour at half of the reserve.
    var steady = List[Sample]()
    for k in range(60):
        steady.append(Sample(Instant(60 * k, 0), Duration64(0), 110, 0))
    var hour = Instant(3600, 0)
    assert_almost_equal(
        training_impulse(steady, Instant(0, 0), hour, reserve, MALE),
        50.14,
        atol=0.01,
    )
    assert_almost_equal(
        training_impulse(steady, Instant(0, 0), hour, reserve, FEMALE),
        59.46,
        atol=0.01,
    )


def test_heart_limits() raises:
    assert_almost_equal(
        maximal_heart_rate(Duration64(40, YEAR64)).to(PER_MINUTE64), 180
    )
    for bad in [17.0, 101.0]:
        with assert_raises(contains="from 18 to 100"):
            _ = maximal_heart_rate(Duration64(bad, YEAR64))
    for bad in [(20.0, 180.0), (60.0, 79.0), (60.0, 251.0)]:
        with assert_raises(contains="out of range"):
            _ = HeartReserve(_per_minute(bad[0]), _per_minute(bad[1]))


def test_load_ratio() raises:
    var loads = _values([1, 14, 21, 28, 29], [999, 70, 70, 140, 999])
    # 210 in the last week, and 280 in four weeks.
    assert_almost_equal(
        load_ratio(loads, Day(28)).value(),
        140.0 / 7 / (280.0 / 28 + 999 / 28.0),
    )
    assert_almost_equal(
        load_ratio(_values([14, 22, 28], [70, 70, 140]), Day(28)).value(), 3
    )
    assert_false(Bool(load_ratio(DayValues(), Day(28))))


def _uptake(value: Float64) -> OxygenUptake64:
    """Return a VO2 max in mL/(kg min)."""
    return OxygenUptake64(value, ML_PER_KG_MINUTE)


def test_fitness() raises:
    var thirty = Duration64(30, YEAR64)
    assert_almost_equal(fitness_percentile(MALE, thirty, _uptake(42.4)), 50)
    assert_almost_equal(fitness_percentile(MALE, thirty, _uptake(45.8)), 62.5)
    assert_almost_equal(fitness_percentile(FEMALE, thirty, _uptake(30.2)), 50)
    assert_equal(fitness_percentile(MALE, thirty, _uptake(20)), 5)
    assert_equal(fitness_percentile(MALE, thirty, _uptake(70)), 95)
    var seventy = Duration64(79, YEAR64)
    assert_almost_equal(fitness_percentile(FEMALE, seventy, _uptake(18.3)), 50)
    with assert_raises(contains="valid sex"):
        _ = fitness_percentile(Sex(7), thirty, _uptake(40))
    for bad in [19.0, 80.0]:
        with assert_raises(contains="from 20 to 80"):
            _ = fitness_percentile(MALE, Duration64(bad, YEAR64), _uptake(40))
    for bad in [4.0, 101.0]:
        with assert_raises(contains="from 5 to 100"):
            _ = fitness_percentile(MALE, thirty, _uptake(bad))
    assert_almost_equal(METABOLIC_EQUIVALENT.to(ML_PER_KG_MINUTE), 3.5)
    assert_almost_equal(fitness_hazard(_uptake(38.5), _uptake(35)), 0.87)
    assert_almost_equal(fitness_hazard(_uptake(35), _uptake(42)), 0.87**-2.0)
    with assert_raises(contains="from 5 to 100"):
        _ = fitness_hazard(_uptake(35), _uptake(4))
    assert_almost_equal(
        resting_rate_hazard(_per_minute(70), _per_minute(60)), 1.09
    )
    for bad in [24.0, 151.0]:
        with assert_raises(contains="from 25 to 150"):
            _ = resting_rate_hazard(_per_minute(70), _per_minute(bad))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
