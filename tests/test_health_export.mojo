# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The times, the signals and the reader of an export of the Health app.

`assets/health/export.xml` is a synthetic export of `tools/make_health.mojo`.
"""

from extensions.health.apple_export import (
    HealthReader,
    parse_health_export,
    read_health_export,
)
from extensions.health.instant import (
    Day,
    Instant,
    SECONDS_IN_DAY,
    calendar_day,
    parse_day,
    parse_instant,
)
from extensions.health.records import (
    ASLEEP,
    AWAKE,
    CORE_SLEEP,
    DEEP_SLEEP,
    DayRings,
    HealthData,
    IN_BED,
    REM_SLEEP,
    SLEEP_STAGES,
    Sample,
    SleepSpan,
    SleepStage,
)
from extensions.health.signals import (
    ACTIVE_ENERGY,
    BLOOD_GLUCOSE,
    BODY_HEIGHT,
    BODY_MASS,
    EATEN_PROTEIN,
    HEART_RATE,
    SIGNALS,
    STEPS,
    Signal,
    VO2_MAX,
    all_signal_facts,
    find_signal,
    signal_facts,
    unit_change,
)
from extensions.humanoid.sex import FEMALE, MALE
from loaders.zip import ZIP_STORED, ZipEntry, zip_archive
from std.math import inf, nan
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from test_scratch import TestScratch, temporary_path
from units.si import Duration64, Energy64, MINUTE64, PER_MINUTE64

comptime SAMPLE = "assets/health/export.xml"
comptime WALK = (
    ' sourceName="A" startDate="2026-01-05 07:00:00 -0600"'
    ' endDate="2026-01-05 07:10:00 -0600"'
)


def test_days() raises:
    assert_equal(calendar_day(1970, 1, 1).value, 0)
    assert_equal(calendar_day(2026, 1, 5).value, 20458)
    assert_equal(calendar_day(1900, 1, 1).value, -25567)
    assert_equal(calendar_day(2199, 12, 31).value, 84005)
    # Each day of four centuries of leap rules comes back from its date.
    for value in range(-25567, 84006, 97):
        var date = Day(value).calendar()
        assert_equal(calendar_day(date[0], date[1], date[2]).value, value)
    assert_equal(calendar_day(2000, 2, 29).text(), "2000-02-29")
    assert_equal(calendar_day(2026, 12, 31).plus(1).text(), "2027-01-01")
    # 2026-01-05 is a Monday.
    assert_equal(calendar_day(2026, 1, 5).weekday(), 0)
    assert_equal(calendar_day(1969, 12, 31).weekday(), 2)
    assert_true(Day(0).is_valid())
    assert_false(Day(-25568).is_valid())
    assert_false(Day(84006).is_valid())
    assert_true(Day(3) < Day(4) and Day(4) >= Day(4) and Day(4) == Day(4))
    for bad in [
        (1899, 1, 1),
        (2200, 1, 1),
        (2026, 0, 1),
        (2026, 13, 1),
        (2026, 1, 0),
        (2026, 2, 29),
        (1900, 2, 29),
    ]:
        with assert_raises():
            _ = calendar_day(bad[0], bad[1], bad[2])


def test_instants() raises:
    var evening = parse_instant("2026-01-05 23:30:00 -0600".as_bytes())
    assert_equal(evening.seconds, 20459 * SECONDS_IN_DAY + 5 * 3600 + 1800)
    assert_equal(evening.offset, -21600)
    # The day is the local one, and not that of UTC.
    assert_equal(evening.day().text(), "2026-01-05")
    assert_equal(evening.clock().value, 84600)
    var same = parse_instant("2026-01-06 11:00:00 +0530".as_bytes())
    assert_true(evening == same)
    assert_false(evening < same)
    assert_equal(evening.until(same).value, 0)
    var later = parse_instant("2026-01-06 00:00:01 -0600".as_bytes())
    assert_true(evening < later)
    assert_equal(evening.until(later).value, 1801)
    assert_equal(later.until(evening).value, -1801)
    for bad in [
        "2026-01-05 23:30:00",
        "2026/01-05 23:30:00 -0600",
        "2026-01/05 23:30:00 -0600",
        "2026-01-05T23:30:00 -0600",
        "2026-01-05 23.30:00 -0600",
        "2026-01-05 23:30.00 -0600",
        "2026-01-05 23:30:00Z-0600",
        "2026-01-05 23:30:00 *0600",
        "2026-01-05 24:00:00 -0600",
        "2026-01-05 23:60:00 -0600",
        "2026-01-05 23:00:60 -0600",
        "2026-01-05 2x:30:00 -0600",
        "2026-01-05 23:30:/0 -0600",
    ]:
        with assert_raises():
            _ = parse_instant(String(bad).as_bytes())
    with assert_raises(contains="too short"):
        _ = parse_day("2026-1-5".as_bytes())


def test_signals() raises:
    var all = all_signal_facts()
    assert_equal(len(all), SIGNALS)
    for k in range(SIGNALS):
        assert_equal(find_signal(all[k].identifier).value().value, k)
        assert_equal(signal_facts(Signal(k)).name, all[k].name)
        # Each unit is one that the reader can turn into itself.
        assert_equal(unit_change(all[k].unit, all[k].unit).apply(3), 3)
    assert_equal(signal_facts(STEPS).unit, "count")
    assert_true(signal_facts(EATEN_PROTEIN).adds_up)
    assert_false(signal_facts(HEART_RATE).adds_up)
    assert_equal(
        signal_facts(VO2_MAX).identifier, "HKQuantityTypeIdentifierVO2Max"
    )
    assert_false(Bool(find_signal("HKQuantityTypeIdentifierUVExposure")))
    for bad in [-1, SIGNALS]:
        with assert_raises(contains="55 signals"):
            _ = signal_facts(Signal(bad))


def test_units() raises:
    def check(value: Float64, old: String, new: String, want: Float64) raises:
        assert_almost_equal(
            unit_change(old, new).apply(value), want, rtol=1e-12
        )

    check(1, "mi", "km", 1.609344)
    check(150, "lb", "kg", 68.0388555)
    check(500, "Cal", "kcal", 500)
    check(1, "kcal", "kJ", 4.184)
    check(98.6, "degF", "degC", 37)
    check(37, "degC", "degF", 98.6)
    check(98.6, "degF", "degF", 98.6)
    # 5.5 mmol/L of glucose, with the molar mass in the unit.
    check(5.5, "mmol<180.15588000005408>/L", "mg/dL", 99.08573400002974)
    for bad in [
        ("furlong", "km"),
        ("km", "furlong"),
        ("km", "kg"),
        ("mmol<0>/L", "mg/dL"),
        ("mmol<inf>/L", "mg/dL"),
        ("mmol<180>/dL", "mg/dL"),
    ]:
        with assert_raises():
            _ = unit_change(bad[0], bad[1])


def test_records() raises:
    var data = HealthData()
    assert_equal(len(data.source_order()), 0)
    var phone = data.add_source("Phone", False)
    var watch = data.add_source("Watch", True)
    assert_equal(data.add_source("Phone", False), phone)
    assert_equal(data.source_order(), [watch, phone])
    var late = Sample(Instant(900, 0), Duration64(60), 5, phone)
    data.add_sample(STEPS, late)
    data.add_sample(STEPS, Sample(Instant(300, 0), Duration64(0), 7, watch))
    assert_equal(late.end(), 960)
    var sorted = data.sorted_samples(STEPS)
    assert_equal(sorted[0].value, 7)
    assert_equal(data.samples[STEPS.value][0].value, 5)
    with assert_raises(contains="55 signals"):
        data.add_sample(Signal(99), late)
    with assert_raises(contains="55 signals"):
        _ = data.sorted_samples(Signal(-1))
    for bad in [inf[DType.float64](), nan[DType.float64]()]:
        with assert_raises(contains="finite"):
            data.add_sample(
                STEPS, Sample(Instant(0, 0), Duration64(1), bad, phone)
            )
        with assert_raises(contains="before its start"):
            data.add_sample(
                STEPS, Sample(Instant(0, 0), Duration64(bad), 1, phone)
            )
    with assert_raises(contains="before its start"):
        data.add_sample(STEPS, Sample(Instant(0, 0), Duration64(-1), 1, phone))
    for bad in [-1, 2]:
        with assert_raises(contains="one of the sources"):
            data.add_sample(STEPS, Sample(Instant(0, 0), Duration64(1), 1, bad))
    data.add_sleep(SleepSpan(Instant(0, 0), Duration64(60), ASLEEP, watch))
    for bad in [-1, SLEEP_STAGES]:
        with assert_raises(contains="6 stages"):
            data.add_sleep(
                SleepSpan(Instant(0, 0), Duration64(60), SleepStage(bad), watch)
            )
    with assert_raises(contains="one of the sources"):
        data.add_sleep(SleepSpan(Instant(0, 0), Duration64(60), ASLEEP, 7))
    assert_equal(len(data.sleep), 1)
    assert_true(ASLEEP.is_asleep() and REM_SLEEP.is_asleep())
    assert_false(AWAKE.is_asleep() or SleepStage(6).is_asleep())


def test_rings() raises:
    def closed(move: Float64, exercise: Float64, stand: Int, goal: Int) -> Int:
        return DayRings(
            Day(0),
            Energy64(move),
            Energy64(Float64(goal)),
            Duration64(exercise),
            Duration64(Float64(goal)),
            stand,
            goal,
        ).closed()

    assert_equal(closed(10, 10, 10, 10), 3)
    assert_equal(closed(9, 10, 10, 10), 2)
    assert_equal(closed(10, 9, 9, 10), 1)
    # A day with no goals closes nothing.
    assert_equal(closed(10, 10, 10, 0), 0)


def _check_sample(data: HealthData) raises:
    """Check the records of the synthetic export."""
    assert_equal(data.refused, 0)
    assert_equal(len(data.sources), 4)
    assert_equal(data.sources[0].name, "Synthetic Phone")
    assert_equal(data.sources[2].name, "Synthetic Sleep & Rest")
    assert_equal(len(data.source_order()), 4)
    assert_true(data.sources[1].is_watch and not data.sources[0].is_watch)
    assert_equal(data.born.value().text(), "1981-05-20")
    assert_true(data.sex.value() == MALE)
    assert_equal(len(data.rings), 35)
    assert_equal(len(data.workouts), 10)
    assert_almost_equal(data.samples[BODY_HEIGHT.value][0].value, 1.78)
    # The scale writes pounds.
    assert_almost_equal(data.samples[BODY_MASS.value][0].value, 87.9, atol=2)
    var run = data.workouts[0].copy()
    assert_equal(run.kind, "Running")
    assert_almost_equal(
        run.time.value, run.start.until(run.end).value, atol=1e-6
    )
    assert_true(run.distance.value > 4000)
    assert_true(run.mean_rate.value < run.top_rate.value)
    # These exports have no active energy in the workout.
    assert_equal(run.energy.value, 0)


def test_sample_export() raises:
    var data = read_health_export(SAMPLE)
    _check_sample(data)
    assert_equal(len(data.samples[HEART_RATE.value]), 594)
    # A reader that keeps one signal still has the sleep and the workouts.
    var steps = read_health_export(SAMPLE, [STEPS])
    assert_equal(
        len(steps.samples[STEPS.value]), len(data.samples[STEPS.value])
    )
    assert_equal(len(steps.samples[HEART_RATE.value]), 0)
    assert_equal(len(steps.sleep), len(data.sleep))


def test_parts() raises:
    # A part can end inside a tag, a name or a date.
    var text = Path(SAMPLE).read_text()
    for size in [7, 4099]:
        var reader = HealthReader()
        var bytes = text.as_bytes()
        # The small parts need only the start of the file.
        var stop = len(bytes) if size > 100 else 6000
        for at in range(0, stop, size):
            reader.feed(bytes[at : min(at + size, stop)])
        if size > 100:
            _check_sample(reader^.finish())
        else:
            with assert_raises(contains="ends too soon"):
                _ = reader^.finish()


def _export(parts: String) -> String:
    """Return a small export."""
    return String("<HealthData locale='en'>", parts, "</HealthData>")


def _record(kind: String, unit: String, value: String) -> String:
    """Return a record of a walk."""
    return String(
        '<Record type="HKQuantityTypeIdentifier',
        kind,
        '" unit="',
        unit,
        '"',
        WALK,
        ' value="',
        value,
        '"/>',
    )


def test_zip_files() raises:
    var text = Path(SAMPLE).read_bytes()
    var files: List[ZipEntry] = [
        ZipEntry("apple_health_export/export_cda.xml", ZIP_STORED, [60]),
        ZipEntry("apple_health_export/export.xml", ZIP_STORED, text.copy()),
    ]
    with TestScratch():
        var path = temporary_path("export.zip")
        Path(path).write_bytes(zip_archive(files))
        var data = read_health_export(path, [STEPS])
        var same = read_health_export(SAMPLE, [STEPS])
        assert_equal(
            len(data.samples[STEPS.value]), len(same.samples[STEPS.value])
        )
        assert_equal(len(data.workouts), len(same.workouts))
        # A zip file with another file only, and a file that is no export.
        Path(path).write_bytes(zip_archive([files[0].copy()]))
        with assert_raises(contains="must hold one export.xml"):
            _ = read_health_export(path)
        var empty = files[1].copy()
        empty.data = []
        Path(path).write_bytes(zip_archive([empty^]))
        with assert_raises(contains="not an export"):
            _ = read_health_export(path)
        Path(path).write_bytes(List[UInt8]())
        with assert_raises(contains="not an export"):
            _ = read_health_export(path)


def test_refused_records() raises:
    var walk = _record("StepCount", "count", "100")
    var data = parse_health_export(
        _export(
            String(
                walk,
                # A type that this package does not read is not an error.
                _record("UVExposure", "count", "1"),
                _record("StepCount", "furlong", "100"),
                _record("StepCount", "count", "many"),
                _record("StepCount", "count", "inf"),
                walk.replace("07:10:00", "06:10:00"),
                walk.replace("2026-01-05 07:00", "2026-13-05 07:00"),
                '<Record type="HKCategoryTypeIdentifierSleepAnalysis"',
                WALK,
                ' value="HKCategoryValueSleepAnalysisDreaming"/>',
                '<ActivitySummary dateComponents="1969-13-01"/>',
                '<Workout workoutActivityType="HKWorkoutActivityTypeYoga"/>',
                # This belongs to the workout that could not be read.
                "<WorkoutStatistics/></Workout>",
                '<Workout workoutActivityType="HKWorkoutActivityTypeYoga"',
                ' duration="9" durationUnit="min" sourceName="A"',
                ' startDate="2026-01-05 07:00:00 -0600"',
                ' endDate="2026-01-05 06:00:00 -0600"/>',
            )
        )
    )
    assert_equal(len(data.samples[STEPS.value]), 1)
    assert_equal(data.refused, 9)
    assert_equal(len(data.workouts), 0)


def test_sleep_stages() raises:
    var text = String()
    var names: List[String] = [
        "InBed",
        "Awake",
        "Asleep",
        "AsleepCore",
        "AsleepDeep",
        "AsleepREM",
        "AsleepUnspecified",
    ]
    for name in names:
        text += String(
            '<Record type="HKCategoryTypeIdentifierSleepAnalysis"',
            WALK,
            ' value="HKCategoryValueSleepAnalysis',
            name,
            '"/>',
        )
    var data = parse_health_export(_export(text))
    var want = [
        IN_BED,
        AWAKE,
        ASLEEP,
        CORE_SLEEP,
        DEEP_SLEEP,
        REM_SLEEP,
        ASLEEP,
    ]
    assert_equal(len(data.sleep), 7)
    for k in range(7):
        assert_true(data.sleep[k].stage == want[k])
        assert_equal(data.sleep[k].time.value, 600)


def test_workouts() raises:
    # Before iOS 16 the totals are in the workout itself.
    var old = String(
        '<Workout workoutActivityType="HKWorkoutActivityTypeCycling"',
        ' duration="600" durationUnit="s" totalDistance="2"',
        ' totalDistanceUnit="mi" totalEnergyBurned="100"',
        ' totalEnergyBurnedUnit="Cal"',
        WALK,
        "/>",
        # No workout is open here.
        '<WorkoutStatistics type="HKQuantityTypeIdentifierHeartRate"/>',
    )
    # iOS 16 writes the start date of the statistics twice.
    var new = String(
        '<Workout workoutActivityType="HKWorkoutActivityTypeWalking"',
        ' duration="10" durationUnit="min"',
        WALK,
        "><MetadataEntry key='a' value='b > c'/>",
        '<WorkoutStatistics type="HKQuantityTypeIdentifierActiveEnergyBurned"',
        WALK,
        WALK,
        ' sum="55" unit="Cal"/>',
        '<WorkoutStatistics type="HKQuantityTypeIdentifierDistanceCycling"',
        ' sum="1.5" unit="km"/>',
        '<WorkoutStatistics type="HKQuantityTypeIdentifierHeartRate"',
        ' average="120" maximum="140" unit="count/min"/>',
        '<WorkoutStatistics type="HKQuantityTypeIdentifierStepCount"/>',
        '<WorkoutStatistics type="HKQuantityTypeIdentifierHeartRate"/>',
        "</Workout>",
    )
    var data = parse_health_export(_export(old + new))
    assert_equal(len(data.workouts), 2)
    assert_equal(data.workouts[0].kind, "Cycling")
    assert_almost_equal(data.workouts[0].time.to(MINUTE64), 10)
    assert_almost_equal(data.workouts[0].distance.value, 3218.688)
    assert_almost_equal(data.workouts[0].energy.value, 418400)
    assert_equal(data.workouts[0].mean_rate.value, 0)
    assert_almost_equal(data.workouts[1].energy.value, 55 * 4184)
    assert_almost_equal(data.workouts[1].distance.value, 1500)
    assert_almost_equal(data.workouts[1].mean_rate.to(PER_MINUTE64), 120)
    assert_almost_equal(data.workouts[1].top_rate.to(PER_MINUTE64), 140)
    # The last statistics has no numbers.
    assert_equal(data.refused, 1)


def test_other_elements() raises:
    var pressure = _record("BloodGlucose", "mg/dL", "95")
    var data = parse_health_export(
        String(
            "<!DOCTYPE HealthData [ <!ATTLIST broken ]>\n",
            _export(
                String(
                    "<!-- <Record type='a'> -->",
                    "<Me HKCharacteristicTypeIdentifierBiologicalSex=",
                    '"HKBiologicalSexFemale"/>',
                    pressure,
                    "<Correlation type='meal'>",
                    pressure,
                    "</Correlation>",
                    "<Correlation type='empty'/>",
                    pressure.replace('"A"', '"&lt;B&gt; &amp; &quot;C&apos;"'),
                    "<Unknown a='b'/>",
                    "<Record />",
                )
            ),
        )
    )
    # The one inside the correlation is a copy.
    assert_equal(len(data.samples[BLOOD_GLUCOSE.value]), 2)
    assert_equal(data.sources[1].name, "<B> & \"C'")
    assert_equal(data.refused, 0)
    assert_false(Bool(data.born))
    assert_true(data.sex.value() == FEMALE)
    var unknown = parse_health_export(
        _export(
            '<Me HKCharacteristicTypeIdentifierBiologicalSex="'
            'HKBiologicalSexNotSet"/>'
        )
    )
    assert_false(Bool(unknown.sex))


def test_a_watch_with_any_name() raises:
    var text = _record("StepCount", "count", "1").replace(
        'sourceName="A"',
        (
            'sourceName="Time" device="&lt;&lt;HKDevice: 0x1&gt;, name:Apple'
            ' Watch"'
        ),
    )
    var data = parse_health_export(_export(text))
    assert_true(data.sources[0].is_watch)


def test_broken_files() raises:
    for text in [
        String(""),
        String("PK"),
        String("<?xml version='1.0'?><Health"),
        String("no export at all, and longer than the name of the root"),
    ]:
        with assert_raises(contains="not an export"):
            _ = parse_health_export(text)
    for text in [
        "<HealthData",
        "<HealthData>",
        "<HealthData><",
        "<HealthData><!-- a",
        "<HealthData><Record type=",
        "<HealthData><Record type='a",
    ]:
        with assert_raises(contains="ends too soon"):
            _ = parse_health_export(String(text))
    with assert_raises(contains="55 signals"):
        _ = HealthReader([Signal(99)])
    with assert_raises():
        _ = read_health_export("assets/health/missing.xml")
    var path = temporary_path("small.xml")
    Path(path).write_text(_export(_record("ActiveEnergyBurned", "kJ", "4.184")))
    var small = read_health_export(path, [ACTIVE_ENERGY])
    assert_almost_equal(small.samples[ACTIVE_ENERGY.value][0].value, 1)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
