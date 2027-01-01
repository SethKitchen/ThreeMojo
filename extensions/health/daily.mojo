# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""One number for each day, from the samples of many devices.

- `daily_totals` adds up a signal such as steps, and counts each minute once.
- `daily_means` takes the mean of a signal such as the heart rate.
- `DayValues` holds the result, and `mean_between` gives a typical day.
- `unusual_days` finds the days that differ from the weeks before them.

A phone in a pocket and a watch on a wrist count the same steps. The export
has both records, and their plain sum is too large. `daily_totals` takes the
sources in an order. A sample counts only for the part of its time that no
better source covers. So the phone fills the hours without the watch.

A sample that passes midnight is split between the days by time.
"""

from extensions.health.instant import Day, SECONDS_IN_DAY
from extensions.health.records import HealthData, Sample
from extensions.health.signals import Signal, signal_facts
from extensions.numerics.order import ascending_order, sorted_values

comptime NORMAL_SPREAD = 1.4826
"""The standard deviation of a normal spread over its median absolute
deviation."""


struct DayValues(Copyable, Movable):
    """One number for each day that has one."""

    var days: List[Day]
    """The days, the earliest first."""
    var values: List[Float64]
    """The number of each day, in the unit of the signal."""

    def __init__(out self):
        """Create a record of no days."""
        self.days = List[Day]()
        self.values = List[Float64]()

    def mean_between(
        self, first: Day, last: Day, least_days: Int = 4
    ) raises -> Optional[Float64]:
        """Return the mean of the days that have a number.

        Args:
            first: The first day.
            last: The last day, which counts too.
            least_days: The fewest days with a number that give a mean, 1 or
                more. Studies of steps often ask for 4 days in a week.

        Returns:
            The mean, or nothing when too few days have a number.

        Raises:
            Error: If the last day is before the first one, or the count is
                below 1.
        """
        if last < first or least_days < 1:
            raise Error("A mean needs days in order, and one day or more")
        var total = 0.0
        var count = 0
        for k in range(len(self.days)):
            if first <= self.days[k] <= last:
                total += self.values[k]
                count += 1
        if count < least_days:
            return None
        return total / Float64(count)


struct _DaySums(Movable):
    """The sum and the count of each day, in any order of the days."""

    var place: Dict[Int, Int]
    var days: List[Float64]
    var sums: List[Float64]
    var counts: List[Int]

    def __init__(out self):
        """Create sums of no days."""
        self.place = Dict[Int, Int]()
        self.days = List[Float64]()
        self.sums = List[Float64]()
        self.counts = List[Int]()

    def add(mut self, day: Int, amount: Float64) raises:
        """Add an amount to a day."""
        if day not in self.place:
            self.place[day] = len(self.days)
            self.days.append(Float64(day))
            self.sums.append(0)
            self.counts.append(0)
        var at = self.place[day]
        self.sums[at] += amount
        self.counts[at] += 1

    def values(self, mean: Bool) -> DayValues:
        """Return the sum or the mean of each day, in the order of time."""
        var out = DayValues()
        for k in ascending_order(self.days):
            var count = Float64(self.counts[k]) if mean else 1.0
            out.days.append(Day(Int(self.days[k])))
            out.values.append(self.sums[k] / count)
        return out^


@fieldwise_init
struct _Cover(ImplicitlyCopyable, Movable):
    """A time that a source covers, in seconds since 1970."""

    var start: Int
    var end: Int


def _joined(var covers: List[_Cover]) -> List[_Cover]:
    """Return the same time as covers that do not touch, in order."""

    def before(a: _Cover, b: _Cover) -> Bool:
        return a.start < b.start

    sort(covers, before)
    var out = List[_Cover]()
    for cover in covers:
        var last = len(out) - 1
        if last >= 0 and cover.start <= out[last].end:
            out[last].end = max(out[last].end, cover.end)
        else:
            out.append(cover)
    return out^


def _add_part(mut sums: _DaySums, sample: Sample, start: Int, end: Int) raises:
    """Add the part of a sample between two times to its days."""
    var offset = sample.start.offset
    var at = start
    while at < end:
        var day = (at + offset) // SECONDS_IN_DAY
        var midnight = (day + 1) * SECONDS_IN_DAY - offset
        var stop = min(end, midnight)
        sums.add(day, sample.value * Float64(stop - at) / sample.time.value)
        at = stop


def daily_totals(
    data: HealthData, signal: Signal, order: List[Int]
) raises -> DayValues:
    """Return the total of each day, with each time counted once.

    Args:
        data: The records.
        signal: A signal whose samples add up.
        order: The sources to use, the best one first. See
            `HealthData.source_order`. A source that is not in it is left
            out.

    Returns:
        The total of each day that has a sample, in the unit of the signal.

    Raises:
        Error: If the signal is not valid or does not add up, or the order
            names a source that is not there or names one twice.
    """
    if not signal_facts(signal).adds_up:
        raise Error("The samples of this signal do not add up")
    var groups = List[List[Sample]]()
    for _ in range(len(data.sources)):
        groups.append(List[Sample]())
    for sample in data.sorted_samples(signal):
        groups[sample.source].append(sample)
    var sums = _DaySums()
    var covers = List[_Cover]()
    var used = List[Bool](length=len(groups), fill=False)
    for source in order:
        if source < 0 or source >= len(groups):
            raise Error("The order names a source that is not there")
        if used[source]:
            raise Error("The order must name a source once")
        used[source] = True
        var fresh = covers.copy()
        var first = 0
        for sample in groups[source]:
            var at = sample.start.seconds
            var end = sample.end()
            fresh.append(_Cover(at, end))
            while first < len(covers) and covers[first].end <= at:
                first += 1
            if at == end:
                if first == len(covers) or covers[first].start > at:
                    sums.add(sample.start.day().value, sample.value)
                continue
            # Walk over the covers of the better sources.
            var k = first
            while k < len(covers) and covers[k].start < end:
                _add_part(sums, sample, at, covers[k].start)
                at = covers[k].end
                k += 1
            _add_part(sums, sample, at, end)
        covers = _joined(fresh^)
    return sums.values(False)


def daily_means(data: HealthData, signal: Signal) raises -> DayValues:
    """Return the mean of the samples of each day.

    Args:
        data: The records.
        signal: A signal whose samples do not add up. The heart rate has more
            samples during exercise, so its mean is above the mean over time.

    Returns:
        The mean of each day that has a sample, in the unit of the signal.

    Raises:
        Error: If the signal is not valid, or its samples add up.
    """
    if signal_facts(signal).adds_up:
        raise Error("The samples of this signal add up, and have no mean")
    var sums = _DaySums()
    for sample in data.samples[signal.value]:
        sums.add(sample.start.day().value, sample.value)
    return sums.values(True)


def middle_value(values: List[Float64]) raises -> Float64:
    """Return the median.

    Args:
        values: The numbers, one or more.

    Returns:
        The middle one, or the mean of the middle two.

    Raises:
        Error: If there is no number.
    """
    if len(values) == 0:
        raise Error("A median needs a number")
    var ordered = sorted_values(values)
    var half = len(ordered) // 2
    return 0.5 * (ordered[half] + ordered[(len(ordered) - 1) // 2])


@fieldwise_init
struct DayDifference(ImplicitlyCopyable, Movable):
    """How a day differs from the days before it."""

    var day: Day
    """The day."""
    var value: Float64
    """Its number."""
    var usual: Float64
    """The median of the days before it."""
    var score: Float64
    """The difference, as a multiple of the usual spread."""


def unusual_days(
    values: DayValues,
    score: Float64 = 3.0,
    window: Int = 28,
    least_days: Int = 14,
) raises -> List[DayDifference]:
    """Return the days that differ from the person's own recent days.

    The usual level is the median of the days before, and the usual spread is
    1.4826 times their median absolute deviation. One odd day moves neither
    of them much. A high resting heart rate with a low variability can come
    with an illness, a short night, alcohol or hard training. The result says
    that a day is different, and not why. It is not a diagnosis.

    Args:
        values: The number of each day.
        score: The least difference to report, as a multiple of the spread.
            Above 0.
        window: How many days before to look at, from 1.
        least_days: The fewest of them that must have a number, from 1.

    Returns:
        The unusual days, the earliest first. A day after days with no spread
        at all is left out.

    Raises:
        Error: If a limit is out of range.
    """
    if not (score > 0) or window < 1 or least_days < 1:
        raise Error("A search for unusual days needs limits above 0")
    var out = List[DayDifference]()
    for k in range(len(values.days)):
        var recent = List[Float64]()
        for j in range(k):
            if values.days[j].value >= values.days[k].value - window:
                recent.append(values.values[j])
        if len(recent) < least_days:
            continue
        var usual = middle_value(recent)
        var gaps = List[Float64]()
        for value in recent:  # pragma: no branch
            gaps.append(abs(value - usual))
        var spread = NORMAL_SPREAD * middle_value(gaps)
        if spread == 0:
            continue
        var found = (values.values[k] - usual) / spread
        if abs(found) >= score:
            out.append(
                DayDifference(values.days[k], values.values[k], usual, found)
            )
    return out^
