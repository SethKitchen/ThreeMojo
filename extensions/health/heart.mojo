# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The heart rate in exercise: zones, training load and cardio fitness.

- `maximal_heart_rate` estimates the highest heart rate from the age.
- `HeartReserve` gives the zone of a heart rate.
- `zone_times` gives the time of a workout in each zone.
- `training_impulse` gives the training load of a workout.
- `load_ratio` compares the last week with the last four.
- `fitness_percentile` places a VO2 max among adults of the same age and sex.
- `fitness_hazard` and `resting_rate_hazard` tell what a difference of the two
  markers goes with.

The equations are these:

- The highest heart rate is `208 - 0.7 age` (Tanaka, Monahan and Seals,
  Journal of the American College of Cardiology 37, 2001).
- The reserve is the highest rate less the resting rate. The zones are those
  of the American College of Sports Medicine: 30, 40, 60 and 90 percent of
  the reserve.
- The training impulse of Banister is `t x a exp(b x)`, with t the minutes
  and x the share of the reserve. a and b are 0.64 and 1.92 for men, and 0.86
  and 1.67 for women.
- The percentiles of VO2 max are those of the FRIEND registry (Kaminsky,
  Arena and Myers, Mayo Clinic Proceedings 90, 2015).

A highest heart rate that was measured is better than the estimate, whose
standard error is about 7 to 11 beats in a minute.
"""

from extensions.health.daily import DayValues
from extensions.health.instant import Day, Instant
from extensions.health.records import Sample
from extensions.humanoid.sex import FEMALE, Sex
from std.math import exp
from units.quantity import Quantity, Unit
from units.si import Duration64, Frequency64, MINUTE64, PER_MINUTE64, YEAR64

comptime OxygenUptake64 = Quantity[3, -1, -1, 0, 0, DType.float64]
"""The oxygen that a mass of body uses in a time, such as VO2 max."""
comptime ML_PER_KG_MINUTE = Unit[3, -1, -1, 0, 0, DType.float64](
    1e-6 / 60.0, "mL/(kg min)"
)
"""A milliliter of oxygen in a minute for each kilogram of the body."""
comptime METABOLIC_EQUIVALENT = OxygenUptake64(3.5, ML_PER_KG_MINUTE)
"""The oxygen uptake at rest, 1 MET."""

comptime HEART_ZONES = 5
"""The number of zones."""
comptime LONGEST_HOLD = Duration64(1, MINUTE64)
"""How long a reading of the heart rate counts when no other one follows: one
minute."""
comptime ACUTE_DAYS = 7
"""The days of the recent load."""
comptime CHRONIC_DAYS = 28
"""The days of the usual load."""
comptime _MEN = (
    "29.0 32.1 40.1 48.0 55.2 61.8 66.3 27.2 30.2 35.9 42.4 49.2 56.5 59.8 "
    "24.2 26.8 31.9 37.8 45.0 52.1 55.6 20.9 22.8 27.1 32.6 39.7 45.6 50.7 "
    "17.4 19.8 23.7 28.2 34.5 40.3 43.0 16.3 17.1 20.4 24.4 30.4 36.6 39.7"
)
comptime _WOMEN = (
    "21.7 23.9 30.5 37.6 44.7 51.3 56.0 19.0 20.9 25.3 30.2 36.1 41.4 45.8 "
    "17.0 18.8 22.1 26.7 32.4 38.4 41.7 16.0 17.3 19.9 23.4 27.6 32.0 35.9 "
    "13.4 14.6 17.2 20.0 23.8 27.0 29.4 13.1 13.6 15.6 18.3 20.8 23.1 24.1"
)


@fieldwise_init
struct HeartZone(Equatable, ImplicitlyCopyable, Writable):
    """How hard the heart works."""

    var value: Int
    """The number of the zone, from 0 to 4."""

    def is_valid(self) -> Bool:
        """Return True if this names a zone.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < HEART_ZONES


comptime VERY_LIGHT = HeartZone(0)
"""Below 30 percent of the reserve."""
comptime LIGHT = HeartZone(1)
"""From 30 percent."""
comptime MODERATE = HeartZone(2)
"""From 40 percent, as in a brisk walk."""
comptime VIGOROUS = HeartZone(3)
"""From 60 percent, as in a run."""
comptime NEAR_MAXIMAL = HeartZone(4)
"""From 90 percent."""


def maximal_heart_rate(age: Duration64) raises -> Frequency64:
    """Return the highest heart rate that the age predicts.

    Args:
        age: The age, from 18 to 100 years.

    Returns:
        `208 - 0.7 age` beats in a minute.

    Raises:
        Error: If the age is out of range.
    """
    var years = age.to(YEAR64)
    if not (18 <= years <= 100):
        raise Error("The age of an adult must be from 18 to 100 years")
    return Frequency64(208 - 0.7 * years, PER_MINUTE64)


struct HeartReserve(ImplicitlyCopyable, Movable):
    """The range from the resting heart rate to the highest one."""

    var resting: Frequency64
    """The resting heart rate."""
    var highest: Frequency64
    """The highest heart rate."""

    def __init__(out self, resting: Frequency64, highest: Frequency64) raises:
        """Create a range.

        Args:
            resting: The resting heart rate, from 25 beats in a minute.
            highest: The highest one, at least 20 above it and at most 250.

        Raises:
            Error: If a rate is out of range.
        """
        var low = resting.to(PER_MINUTE64)
        var high = highest.to(PER_MINUTE64)
        if not (low >= 25) or not (low + 20 <= high <= 250):
            raise Error("The heart rates at rest and at most are out of range")
        self.resting = resting
        self.highest = highest

    def share(self, rate: Frequency64) -> Float64:
        """Return where a heart rate is in the range.

        Args:
            rate: The heart rate.

        Returns:
            0 at rest or below, and 1 at the highest rate or above.
        """
        var share = (rate.value - self.resting.value) / (
            self.highest.value - self.resting.value
        )
        return min(max(share, 0.0), 1.0)

    def zone(self, rate: Frequency64) -> HeartZone:
        """Return the zone of a heart rate.

        Args:
            rate: The heart rate.

        Returns:
            The zone.
        """
        # A rate at the start of a zone is in it, whatever the rounding.
        var share = self.share(rate) + 1e-9
        var zone = 0
        for start in [0.3, 0.4, 0.6, 0.9]:  # pragma: no branch
            if share >= start:
                zone += 1
        return HeartZone(zone)


@fieldwise_init
struct _Hold(ImplicitlyCopyable, Movable):
    """A heart rate and how long it lasts."""

    var rate: Frequency64
    var time: Duration64


def _holds(
    rates: List[Sample], start: Instant, end: Instant
) raises -> List[_Hold]:
    """Return the readings between two moments, each with its time."""
    if end < start:
        raise Error("A workout must not end before its start")
    # Find the first reading at or after the start by halving.
    var low = 0
    var high = len(rates)
    while low < high:
        var middle = (low + high) // 2
        if rates[middle].start < start:
            low = middle + 1
        else:
            high = middle
    var out = List[_Hold]()
    while low < len(rates) and rates[low].start < end:
        var next = end
        if low + 1 < len(rates) and rates[low + 1].start < end:
            next = rates[low + 1].start
        var time = min(rates[low].start.until(next).value, LONGEST_HOLD.value)
        out.append(
            _Hold(Frequency64(rates[low].value, PER_MINUTE64), Duration64(time))
        )
        low += 1
    return out^


def zone_times(
    rates: List[Sample], start: Instant, end: Instant, reserve: HeartReserve
) raises -> List[Duration64]:
    """Return the time in each zone between two moments.

    Each reading counts until the next one, and for one minute at most. So a
    gap in the readings is in no zone.

    Args:
        rates: The heart rates, the earliest first. See
            `HealthData.sorted_samples`.
        start: The start, such as that of a workout.
        end: The end.
        reserve: The range of the heart rate.

    Returns:
        The time in each zone, in the order of `HeartZone`.

    Raises:
        Error: If the end is before the start.
    """
    var out = List[Duration64](length=HEART_ZONES, fill=Duration64(0))
    for hold in _holds(rates, start, end):
        var zone = reserve.zone(hold.rate).value
        out[zone] = out[zone] + hold.time
    return out^


def moderate_time(times: List[Duration64]) raises -> Duration64:
    """Return the time in the zones as time of moderate exercise.

    The World Health Organization asks adults for 150 to 300 minutes of
    moderate exercise in a week. A minute of vigorous exercise counts as two.

    Args:
        times: The time in each zone. See `zone_times`.

    Returns:
        The moderate time plus twice the time above it.

    Raises:
        Error: If there are not 5 times.
    """
    if len(times) != HEART_ZONES:
        raise Error("Each of the 5 zones needs a time")
    return Duration64(
        times[MODERATE.value].value
        + 2 * times[VIGOROUS.value].value
        + 2 * times[NEAR_MAXIMAL.value].value
    )


def training_impulse(
    rates: List[Sample],
    start: Instant,
    end: Instant,
    reserve: HeartReserve,
    sex: Sex,
) raises -> Float64:
    """Return the training load of a workout, by Banister's equation.

    Args:
        rates: The heart rates, the earliest first.
        start: The start of the workout.
        end: The end.
        reserve: The range of the heart rate.
        sex: The sex, which sets the two constants.

    Returns:
        The sum over the readings of the minutes, the share of the reserve
        and its weight. An easy hour gives about 50, and a hard one 150.

    Raises:
        Error: If the end is before the start, or the sex is not valid.
    """
    if not sex.is_valid():
        raise Error("A training impulse needs a valid sex")
    var factor = 0.86 if sex == FEMALE else 0.64
    var power = 1.67 if sex == FEMALE else 1.92
    var total = 0.0
    for hold in _holds(rates, start, end):
        var share = reserve.share(hold.rate)
        total += hold.time.to(MINUTE64) * share * factor * exp(power * share)
    return total


def load_ratio(loads: DayValues, last: Day) -> Optional[Float64]:
    """Return the load of the last week over that of the last four weeks.

    A ratio above 1 tells that the week was harder than usual. It is a
    description, and studies do not agree that it predicts an injury.

    Args:
        loads: The training load of each day with a workout.
        last: The last day of the week.

    Returns:
        The mean of a day in the last 7 days over the mean of a day in the
        last 28. A day with no load counts as 0. Nothing when there is no
        load at all.
    """
    var acute = 0.0
    var chronic = 0.0
    for k in range(len(loads.days)):
        var age = last.value - loads.days[k].value
        if 0 <= age < CHRONIC_DAYS:
            chronic += loads.values[k] / Float64(CHRONIC_DAYS)
            if age < ACUTE_DAYS:
                acute += loads.values[k] / Float64(ACUTE_DAYS)
    if not (chronic > 0):
        return None
    return acute / chronic


def _require_uptake(uptake: OxygenUptake64) raises:
    """Refuse a VO2 max that no person has."""
    if not (5 <= uptake.to(ML_PER_KG_MINUTE) <= 100):
        raise Error("A VO2 max must be from 5 to 100 mL/(kg min)")


def fitness_percentile(
    sex: Sex, age: Duration64, uptake: OxygenUptake64
) raises -> Float64:
    """Return the share of adults of the same age and sex who are less fit.

    Args:
        sex: The sex.
        age: The age, from 20 to 80 years.
        uptake: The VO2 max. An Apple Watch reads about 6 mL/(kg min) below a
            laboratory on average (Lambe and others, PLOS ONE 20, 2025).

    Returns:
        The percentile, from 5 to 95. The registry has no finer ends. It is
        interpolated between its 5th, 10th, 25th, 50th, 75th, 90th and 95th
        percentiles. Each decade of age has its own row.

    Raises:
        Error: If the sex is not valid, the age is out of range, or the uptake
            is not from 5 to 100 mL/(kg min).
    """
    if not sex.is_valid():
        raise Error("A percentile of fitness needs a valid sex")
    var years = age.to(YEAR64)
    if not (20 <= years < 80):
        raise Error("The registry of fitness has ages from 20 to 80 years")
    _require_uptake(uptake)
    var value = uptake.to(ML_PER_KG_MINUTE)
    var shares: List[Float64] = [5, 10, 25, 50, 75, 90, 95]
    var row = 7 * (Int(years) // 10 - 2)
    var table = List[Float64]()
    for part in String(_WOMEN if sex == FEMALE else _MEN).split(
        " "
    ):  # pragma: no branch
        table.append(atof(part))
    if value <= table[row]:
        return shares[0]
    for k in range(1, 7):
        var low = table[row + k - 1]
        var high = table[row + k]
        if value < high:
            return shares[k - 1] + (shares[k] - shares[k - 1]) * (
                value - low
            ) / (high - low)
    return shares[6]


def fitness_hazard(
    uptake: OxygenUptake64, other: OxygenUptake64
) raises -> Float64:
    """Return the hazard of death at one cardio fitness over another.

    The fitness is a marker. Exercise raises it, so do not multiply this
    ratio by that of the exercise.

    Args:
        uptake: The VO2 max. From 5 to 100 mL/(kg min).
        other: The VO2 max to compare it with, in the same range.

    Returns:
        0.87 for each 3.5 mL/(kg min) more, from 33 studies (Kodama and
        others, JAMA 301, 2009).

    Raises:
        Error: If an uptake is out of range.
    """
    for one in [uptake, other]:  # pragma: no branch
        _require_uptake(one)
    return 0.87 ** ((uptake.value - other.value) / METABOLIC_EQUIVALENT.value)


def resting_rate_hazard(
    rate: Frequency64, other: Frequency64
) raises -> Float64:
    """Return the hazard of death at one resting heart rate over another.

    The resting rate is a marker. Exercise lowers it, and some drugs do too.

    Args:
        rate: The resting heart rate. From 25 to 150 beats in a minute.
        other: The rate to compare it with, in the same range.

    Returns:
        1.09 for each 10 beats more, from 46 studies (Zhang, Shen and Qi,
        CMAJ 188, 2016).

    Raises:
        Error: If a rate is out of range.
    """
    for one in [rate, other]:  # pragma: no branch
        if not (25 <= one.to(PER_MINUTE64) <= 150):
            raise Error("A resting heart rate must be from 25 to 150")
    return 1.09 ** ((rate.to(PER_MINUTE64) - other.to(PER_MINUTE64)) / 10)
