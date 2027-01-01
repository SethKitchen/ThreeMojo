# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Nights of sleep, and how regular they are.

- `nights` joins the spans of sleep into nights.
- `sleep_regularity` gives the Sleep Regularity Index.

A night runs from 18:00 to 18:00 on the local clock, and has the date of its
second day. So a nap after lunch counts with the night before it. Each night
comes from one source: the best one that has sleep in it. Two apps that
record the same night do not count twice.

The index is that of Phillips and others, "Irregular sleep/wake patterns are
associated with poorer academic performance and delayed circadian and
sleep/wake timing", Scientific Reports 7, 2017. With s(t) equal to 1 in
sleep and to 0 awake, and with p the share of the time at which s(t) and
s(t + 24 h) agree,

    SRI = 200 p - 100

100 is the same sleep each day, and 0 is a random pattern. The studies sample
s(t) every 30 seconds. This code adds up the time exactly.
"""

from extensions.health.instant import Day, SECONDS_IN_DAY
from extensions.health.records import (
    HealthData,
    SLEEP_STAGES,
    SleepSpan,
    SleepStage,
)
from units.si import Duration64, DurationUnit64

comptime HOUR64 = DurationUnit64(3600.0, "h")
"""An hour."""
comptime NIGHT_SHIFT = 21600
"""The seconds from 18:00, where a night starts, to midnight."""


@fieldwise_init
struct Rest(ImplicitlyCopyable, Movable):
    """A stretch of sleep, in seconds from the start of its night."""

    var start: Int
    """The start."""
    var end: Int
    """The end."""


struct Night(Copyable, Movable):
    """The sleep of one night, with the naps after it."""

    var day: Day
    """The day on which the night ends."""
    var source: Int
    """The index of the source in `HealthData.sources`."""
    var stages: List[Duration64]
    """The time in each stage, in the order of `SleepStage`."""
    var rests: List[Rest]
    """The stretches of sleep, in order and apart from each other."""

    def __init__(out self, day: Day, source: Int):
        """Create a night with no sleep.

        Args:
            day: The day on which it ends.
            source: The index of the source.
        """
        self.day = day
        self.source = source
        self.stages = List[Duration64](length=SLEEP_STAGES, fill=Duration64(0))
        self.rests = List[Rest]()

    def time_in(self, stage: SleepStage) raises -> Duration64:
        """Return the time in a stage.

        Args:
            stage: The stage.

        Returns:
            The time.

        Raises:
            Error: If the stage is not valid.
        """
        if not stage.is_valid():
            raise Error("A stage of sleep must be one of the 6 stages")
        return self.stages[stage.value]

    def asleep(self) -> Duration64:
        """Return the time asleep in all stages.

        Returns:
            The time.
        """
        var total = 0
        for rest in self.rests:
            total += rest.end - rest.start
        return Duration64(Float64(total))


def _night_of(span: SleepSpan) -> Int:
    """Return the number of the night that a span starts in."""
    return (span.start.local() + NIGHT_SHIFT) // SECONDS_IN_DAY


def nights(data: HealthData, order: List[Int]) raises -> List[Night]:
    """Return the nights that have sleep.

    Args:
        data: The records.
        order: The sources to use, the best one first. See
            `HealthData.source_order`.

    Returns:
        The nights, the earliest first. A time that two spans of sleep cover
        counts once, for the first of them.

    Raises:
        Error: If the order names a source that is not there.
    """
    var rank = List[Int](length=len(data.sources), fill=-1)
    for k in range(len(order)):
        if order[k] < 0 or order[k] >= len(rank):
            raise Error("The order names a source that is not there")
        rank[order[k]] = k

    def before(a: SleepSpan, b: SleepSpan) -> Bool:
        return a.start < b.start

    var spans = data.sleep.copy()
    sort(spans, before)
    # The best source with sleep in each night.
    var best = Dict[Int, Int]()
    for span in spans:
        if not span.stage.is_asleep() or rank[span.source] < 0:
            continue
        var night = _night_of(span)
        var known = best.get(night, span.source)
        if rank[span.source] <= rank[known]:
            best[night] = span.source
    var out = List[Night]()
    for span in spans:
        var number = _night_of(span)
        if best.get(number, -1) != span.source:
            continue
        if len(out) == 0 or out[len(out) - 1].day.value != number:
            out.append(Night(Day(number), span.source))
        _add_span(out[len(out) - 1], span)
    return out^


def _add_span(mut night: Night, span: SleepSpan):
    """Add a span to its night."""
    var start = (span.start.local() + NIGHT_SHIFT) % SECONDS_IN_DAY
    var end = min(start + Int(span.time.value), SECONDS_IN_DAY)
    var stage = span.stage.value
    if not span.stage.is_asleep():
        night.stages[stage] = night.stages[stage] + Duration64(
            Float64(end - start)
        )
        return
    var last = len(night.rests) - 1
    if last >= 0:
        start = max(start, night.rests[last].end)
    if start >= end:
        return
    night.stages[stage] = night.stages[stage] + Duration64(Float64(end - start))
    if last >= 0 and start == night.rests[last].end:
        night.rests[last].end = end
    else:
        night.rests.append(Rest(start, end))


def _shared(a: List[Rest], b: List[Rest]) -> Int:
    """Return the seconds of the day at which both nights have sleep."""
    var total = 0
    for one in a:  # pragma: no branch
        for other in b:  # pragma: no branch
            total += max(
                0, min(one.end, other.end) - max(one.start, other.start)
            )
    return total


def sleep_regularity(
    nights: List[Night], least_pairs: Int = 5
) raises -> Optional[Float64]:
    """Return the Sleep Regularity Index.

    Args:
        nights: The nights, the earliest first.
        least_pairs: The fewest pairs of nights that follow each other, from
            1. The study of mortality asks for 5.

    Returns:
        The index, at most 100, or nothing when there are too few pairs. A
        night with no record takes no part, because nothing tells whether the
        person slept.

    Raises:
        Error: If the count of pairs is below 1.
    """
    if least_pairs < 1:
        raise Error("The index of regular sleep needs a pair of nights")
    var pairs = 0
    var differ = 0.0
    for k in range(1, len(nights)):
        if nights[k].day != nights[k - 1].day.plus(1):
            continue
        pairs += 1
        differ += (
            nights[k].asleep().value
            + nights[k - 1].asleep().value
            - 2 * Float64(_shared(nights[k].rests, nights[k - 1].rests))
        )
    if pairs < least_pairs:
        return None
    return 100 - 200 * differ / Float64(pairs * SECONDS_IN_DAY)


def mean_sleep(
    nights: List[Night], first: Day, last: Day, least_nights: Int = 4
) raises -> Optional[Duration64]:
    """Return the mean time asleep of the nights that have a record.

    Args:
        nights: The nights.
        first: The first day on which a night ends.
        last: The last one, which counts too.
        least_nights: The fewest nights that give a mean, from 1.

    Returns:
        The time, or nothing when there are too few nights.

    Raises:
        Error: If the days are not in order, or the count is below 1.
    """
    if last < first or least_nights < 1:
        raise Error("A mean needs days in order, and one night or more")
    var total = 0.0
    var count = 0
    for night in nights:
        if first <= night.day <= last:
            total += night.asleep().value
            count += 1
    if count < least_nights:
        return None
    return Duration64(total / Float64(count))
