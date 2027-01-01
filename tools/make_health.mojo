# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Write the synthetic export of the health tests.

    mojo run --num-threads 1 -I . tools/make_health.mojo

It writes `assets/health/export.xml`, in the format of the Health app. The
person in it does not exist: each number comes from a seeded generator. The
export has 35 days from 2026-02-09. The clock moves one hour ahead on
2026-03-08. A watch and a phone count the same steps, and each has times
without the other. The weight falls by 60 g in a day.

`assets/health/make_health.py` then computes the expected values by Python
libraries.
"""

from extensions.health.instant import Day, SECONDS_IN_DAY, calendar_day
from extensions.numerics.noise import Xorshift64
from tools._fixtures import SEED, normal, rounded, whole, write_text

comptime DAYS = 35
comptime SPRING = 1772956800
"""2026-03-08 08:00 UTC, at which the clock moves from 2:00 to 3:00."""
comptime WATCH = "Synthetic Watch"
comptime PHONE = "Synthetic Phone"
comptime SLEEP_APP = "Synthetic Sleep &amp; Rest"
comptime FOOD_APP = "Synthetic Food Log"

# Before the root, as some versions of iOS write it: an attribute list with
# no end.
comptime DTD = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE HealthData [
<!-- HealthKit Export Version: 14 -->
<!ELEMENT HealthData (ExportDate,Me,(Record|Workout|ActivitySummary)*)>
<!ATTLIST HealthData
  locale CDATA #REQUIRED
<!ELEMENT ExportDate EMPTY>
]>
"""


def _offset(seconds: Int) -> Int:
    """Return the offset of the clock at a time."""
    return -18000 if seconds >= SPRING else -21600


def _two(value: Int) -> String:
    """Return a number with two digits."""
    return String("0" if value < 10 else "", value)


def _stamp(seconds: Int) -> String:
    """Return a time as the Health app writes it."""
    var local = seconds + _offset(seconds)
    var clock = local % SECONDS_IN_DAY
    return String(
        Day(local // SECONDS_IN_DAY).text(),
        " ",
        _two(clock // 3600),
        ":",
        _two(clock // 60 % 60),
        ":",
        _two(clock % 60),
        " -0500" if seconds >= SPRING else " -0600",
    )


def _record(
    mut out: String,
    kind: String,
    source: String,
    unit: String,
    start: Int,
    seconds: Int,
    value: String,
):
    """Add a record of a quantity."""
    out += String(
        ' <Record type="HKQuantityTypeIdentifier',
        kind,
        '" sourceName="',
        source,
        '" unit="',
        unit,
        '" startDate="',
        _stamp(start),
        '" endDate="',
        _stamp(start + seconds),
        '" value="',
        value,
        '"/>\n',
    )


def _sleep(
    mut out: String, source: String, stage: String, start: Int, seconds: Int
):
    """Add a record of sleep."""
    out += String(
        ' <Record type="HKCategoryTypeIdentifierSleepAnalysis" sourceName="',
        source,
        '" startDate="',
        _stamp(start),
        '" endDate="',
        _stamp(start + seconds),
        '" value="HKCategoryValueSleepAnalysis',
        stage,
        '"/>\n',
    )


def _between(mut noise: Xorshift64, low: Int, high: Int) -> Int:
    """Return a random integer, the low end or more and below the high one."""
    return low + Int(noise.uniform() * Float64(high - low))


def _day(mut out: String, mut noise: Xorshift64, day: Int, midnight: Int):
    """Add the records of a day from its midnight."""
    # The steps. The phone lies on a table for a part of the day, and the
    # watch is on its charger in the evening.
    for hour in range(7, 23, 2):
        var start = midnight + hour * 3600 + _between(noise, 0, 1800)
        var time = _between(noise, 300, 1800)
        var steps = _between(noise, 200, 1500)
        if hour != 19:
            _record(
                out, "StepCount", WATCH, "count", start, time, String(steps)
            )
        if _between(noise, 0, 10) < 7:
            var shift = _between(noise, -200, 200)
            _record(
                out,
                "StepCount",
                PHONE,
                "count",
                start + shift,
                time,
                String(steps + _between(noise, -50, 50)),
            )
    if day % 9 == 4:
        # A walk past midnight.
        _record(
            out, "StepCount", WATCH, "count", midnight + 85800, 1500, "1750"
        )
    for quarter in range(1, 4):
        _record(
            out,
            "ActiveEnergyBurned",
            WATCH,
            "Cal",
            midnight + quarter * 21600,
            14400,
            String(rounded(normal(noise, 170, 30), 3)),
        )
    if day % 7 != 6:
        _record(
            out,
            "AppleExerciseTime",
            WATCH,
            "min",
            midnight + 64800,
            _between(noise, 10, 50) * 60,
            String(_between(noise, 10, 50)),
        )
    var illness = 14.0 if day == 24 else 0.0
    _record(
        out,
        "RestingHeartRate",
        WATCH,
        "count/min",
        midnight + 100,
        72000,
        String(whole(normal(noise, 58 + illness, 1.5))),
    )
    _record(
        out,
        "HeartRateVariabilitySDNN",
        WATCH,
        "ms",
        midnight + 14400,
        60,
        String(rounded(normal(noise, 48 - illness, 5), 2)),
    )
    if day % 7 == 2:
        _record(
            out,
            "VO2Max",
            WATCH,
            "mL/min·kg",
            midnight + 65000,
            0,
            String(rounded(normal(noise, 38, 0.5), 1)),
        )
    if day % 4 != 3:
        var pounds = (88 - 0.06 * Float64(day) + normal(noise, 0, 0.4)) / (
            0.45359237
        )
        _record(
            out,
            "BodyMass",
            PHONE,
            "lb",
            midnight + 25200 + _between(noise, 0, 1800),
            0,
            String(rounded(pounds, 1)),
        )


def _night(mut out: String, mut noise: Xorshift64, day: Int, midnight: Int):
    """Add the sleep of the night that starts before a midnight."""
    var start = midnight + whole(normal(noise, -1800, 2400))
    var bed = start - 900
    var kinds: List[String] = [
        "AsleepCore",
        "AsleepDeep",
        "AsleepCore",
        "AsleepREM",
        "Awake",
        "AsleepCore",
        "AsleepREM",
    ]
    if day % 11 == 5:
        # The watch has no charge. An app on the phone hears the sleeper.
        _sleep(
            out,
            SLEEP_APP,
            "AsleepUnspecified",
            start,
            _between(noise, 20000, 27000),
        )
        return
    var at = start
    for kind in kinds:
        var longest = 1200 if kind == "Awake" else 7200
        var time = _between(noise, longest // 4, longest)
        _sleep(out, WATCH, kind, at, time)
        at += time
    _sleep(out, PHONE, "InBed", bed, at - bed + 600)
    _sleep(out, SLEEP_APP, "AsleepUnspecified", bed, at - bed)


def _meals(mut out: String, mut noise: Xorshift64, midnight: Int) raises:
    """Add the food log of a day."""
    var kinds: List[String] = [
        "EnergyConsumed|kcal|700",
        "Protein|g|24",
        "Carbohydrates|g|90",
        "Iron|mg|4.4",
        "Fiber|g|7",
        "Sodium|mg|1100",
        "VitaminC|mg|38",
        "VitaminD|mcg|1.5",
    ]
    for hour in [8, 13, 19]:
        for kind in kinds:
            var parts = kind.split("|")
            var mean = atof(parts[2])
            _record(
                out,
                String("Dietary", parts[0]),
                FOOD_APP,
                String(parts[1]),
                midnight + hour * 3600,
                0,
                String(rounded(mean * noise.between(0.7, 1.3), 3)),
            )


def _workout(mut out: String, mut noise: Xorshift64, midnight: Int):
    """Add a run with its heart rates."""
    var start = midnight + 64800
    var time = _between(noise, 1500, 2400)
    var rate = 95.0
    var sum = 0.0
    var top = 0.0
    var count = 0
    var at = start
    while at < start + time:
        rate += 0.12 * (noise.between(125, 178) - rate) + normal(noise, 0, 2)
        var beat = Float64(whole(rate))
        _record(out, "HeartRate", WATCH, "count/min", at, 0, String(Int(beat)))
        sum += beat
        top = max(top, beat)
        count += 1
        at += _between(noise, 20, 45)
        if count == 20:
            # The sensor loses the pulse.
            at += 180
    out += String(
        ' <Workout workoutActivityType="HKWorkoutActivityTypeRunning"',
        ' duration="',
        Float64(time) / 60,
        '" durationUnit="min" sourceName="',
        WATCH,
        '" startDate="',
        _stamp(start),
        '" endDate="',
        _stamp(start + time),
        '">\n  <WorkoutStatistics type="HKQuantityTypeIdentifier',
        'DistanceWalkingRunning" startDate="',
        _stamp(start),
        '" endDate="',
        _stamp(start + time),
        '" sum="',
        rounded(Float64(time) * 2.7 / 1000, 3),
        '" unit="km"/>\n  <WorkoutStatistics type="HKQuantityTypeIdentifier',
        'HeartRate" startDate="',
        _stamp(start),
        '" endDate="',
        _stamp(start + time),
        '" average="',
        rounded(sum / Float64(count), 3),
        '" minimum="95" maximum="',
        Int(top),
        '" unit="count/min"/>\n </Workout>\n',
    )


def main() raises:
    var noise = Xorshift64(SEED)
    var out = String(
        DTD,
        '<HealthData locale="en_US">\n',
        ' <ExportDate value="2026-03-16 09:00:00 -0500"/>\n',
        ' <Me HKCharacteristicTypeIdentifierDateOfBirth="1981-05-20"',
        ' HKCharacteristicTypeIdentifierBiologicalSex="HKBiologicalSexMale"',
        ' HKCharacteristicTypeIdentifierBloodType="HKBloodTypeNotSet"/>\n',
    )
    _record(out, "Height", PHONE, "cm", 1770638400, 0, "178")
    var first = calendar_day(2026, 2, 9)
    for day in range(DAYS):
        var local = (first.value + day) * SECONDS_IN_DAY
        var midnight = local - _offset(local + 21600)
        _night(out, noise, day, midnight)
        _day(out, noise, day, midnight)
        if day % 3 == 1:
            _meals(out, noise, midnight)
        if day % 7 == 1 or day % 7 == 4:
            _workout(out, noise, midnight)
        out += String(
            ' <ActivitySummary dateComponents="',
            first.plus(day).text(),
            '" activeEnergyBurned="',
            _between(noise, 380, 640),
            '" activeEnergyBurnedGoal="500" activeEnergyBurnedUnit="Cal"',
            ' appleExerciseTime="',
            _between(noise, 5, 55),
            '" appleExerciseTimeGoal="30" appleStandHours="',
            _between(noise, 8, 15),
            '" appleStandHoursGoal="12"/>\n',
        )
    out += "</HealthData>\n"
    write_text("assets/health/export.xml", out)
