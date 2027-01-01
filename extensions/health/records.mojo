# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The records of a person's health: samples, sleep, workouts and rings.

`HealthData` holds them. `apple_export` fills one from the export of the
Health app. An app that reads HealthKit itself can fill one too, with
`HealthData()`, `add_source`, `add_sample`, `add_sleep` and the lists
`workouts` and `rings`.

The records hold health data of a person. Keep them out of a repository.
"""

from extensions.health.instant import Day, Instant
from extensions.health.signals import SIGNALS, Signal, require_signal
from extensions.humanoid.sex import Sex
from std.math import isfinite
from units.si import Duration64, Energy64, Frequency64, Length64

comptime SLEEP_STAGES = 6
"""The number of stages of sleep."""


@fieldwise_init
struct SleepStage(Equatable, ImplicitlyCopyable, Writable):
    """What a sleep record says about a time."""

    var value: Int
    """The number of the stage, from 0 to 5."""

    def is_valid(self) -> Bool:
        """Return True if this names a stage.

        Returns:
            Whether the value is from 0 to 5.
        """
        return 0 <= self.value < SLEEP_STAGES

    def is_asleep(self) -> Bool:
        """Return True if the person sleeps in this stage.

        Returns:
            Whether this is core, deep, REM or unnamed sleep.
        """
        return ASLEEP.value <= self.value < SLEEP_STAGES


comptime IN_BED = SleepStage(0)
comptime AWAKE = SleepStage(1)
comptime ASLEEP = SleepStage(2)
"""Sleep with no stage."""
comptime CORE_SLEEP = SleepStage(3)
"""The stages N1 and N2."""
comptime DEEP_SLEEP = SleepStage(4)
"""The stage N3."""
comptime REM_SLEEP = SleepStage(5)


@fieldwise_init
struct Source(Copyable, Movable):
    """A device or an app that writes records."""

    var name: String
    """The name that the Health app shows."""
    var is_watch: Bool
    """Whether it is an Apple Watch."""


@fieldwise_init
struct Sample(ImplicitlyCopyable, Movable):
    """One measurement."""

    var start: Instant
    """The start."""
    var time: Duration64
    """How long it lasts, 0 for a reading such as a weight."""
    var value: Float64
    """The number, in the unit of the signal."""
    var source: Int
    """The index of the source in `HealthData.sources`."""

    def end(self) -> Int:
        """Return the end in seconds since 1970-01-01 UTC.

        Returns:
            The start plus the time.
        """
        return self.start.seconds + Int(self.time.value)


@fieldwise_init
struct SleepSpan(ImplicitlyCopyable, Movable):
    """A time in one stage of sleep."""

    var start: Instant
    """The start."""
    var time: Duration64
    """How long it lasts."""
    var stage: SleepStage
    """The stage."""
    var source: Int
    """The index of the source in `HealthData.sources`."""


@fieldwise_init
struct Workout(Copyable, Movable):
    """One workout."""

    var kind: String
    """The kind as HealthKit names it, such as `Running`."""
    var start: Instant
    """The start."""
    var end: Instant
    """The end, with the pauses before it."""
    var time: Duration64
    """How long it lasts, without the pauses."""
    var energy: Energy64
    """The active energy, or 0 when there is none."""
    var distance: Length64
    """The distance, or 0 when there is none."""
    var mean_rate: Frequency64
    """The mean heart rate, or 0 when there is none."""
    var top_rate: Frequency64
    """The highest heart rate, or 0 when there is none."""
    var source: Int
    """The index of the source in `HealthData.sources`."""


@fieldwise_init
struct DayRings(Copyable, Movable):
    """The three rings of a day, with their goals."""

    var day: Day
    """The day."""
    var move: Energy64
    """The active energy, the red ring."""
    var move_goal: Energy64
    """Its goal."""
    var exercise: Duration64
    """The time at a brisk walk or above, the green ring."""
    var exercise_goal: Duration64
    """Its goal."""
    var stand_hours: Int
    """The hours with at least a minute on the feet, the blue ring."""
    var stand_goal: Int
    """Its goal."""

    def closed(self) -> Int:
        """Return how many of the rings meet their goal.

        Returns:
            From 0 to 3. A ring with the goal 0 is not met.
        """
        var out = 0
        if 0 < self.move_goal.value <= self.move.value:
            out += 1
        if 0 < self.exercise_goal.value <= self.exercise.value:
            out += 1
        if 0 < self.stand_goal <= self.stand_hours:
            out += 1
        return out


struct HealthData(Movable):
    """All the records of one person."""

    var samples: List[List[Sample]]
    """The samples of each signal, in the order that they were added."""
    var sleep: List[SleepSpan]
    """The spans of sleep."""
    var workouts: List[Workout]
    """The workouts."""
    var rings: List[DayRings]
    """The rings of each day."""
    var sources: List[Source]
    """The devices and apps."""
    var born: Optional[Day]
    """The day of birth, when the person gave it."""
    var sex: Optional[Sex]
    """The sex, when the person gave one of the two that the equations of
    this package have."""
    var refused: Int
    """How many records the reader could not read and left out."""

    def __init__(out self):
        """Create records with nothing in them."""
        self.samples = List[List[Sample]]()
        for _ in range(SIGNALS):  # pragma: no branch
            self.samples.append(List[Sample]())
        self.sleep = List[SleepSpan]()
        self.workouts = List[Workout]()
        self.rings = List[DayRings]()
        self.sources = List[Source]()
        self.born = None
        self.sex = None
        self.refused = 0

    def add_source(mut self, name: String, is_watch: Bool) -> Int:
        """Add a device or an app, or find it.

        Args:
            name: The name.
            is_watch: Whether it is an Apple Watch.

        Returns:
            The index of the source with this name.
        """
        for k in range(len(self.sources)):
            if self.sources[k].name == name:
                return k
        self.sources.append(Source(name, is_watch))
        return len(self.sources) - 1

    def _require_record(self, time: Duration64, source: Int) raises:
        """Refuse a time that runs backward, or a source that is not here."""
        if not (0 <= time.value <= Float64.max_finite):
            raise Error("A record must not end before its start")
        if source < 0 or source >= len(self.sources):
            raise Error("A record needs one of the sources")

    def add_sample(mut self, signal: Signal, sample: Sample) raises:
        """Add a sample of a signal.

        Args:
            signal: The signal.
            sample: The sample, in the unit of the signal.

        Raises:
            Error: If the signal or the source is not valid, the value is not
                finite, or the sample ends before its start.
        """
        require_signal(signal)
        self._require_record(sample.time, sample.source)
        if not isfinite(sample.value):
            raise Error("The value of a sample must be finite")
        self.samples[signal.value].append(sample)

    def add_sleep(mut self, span: SleepSpan) raises:
        """Add a span of sleep.

        Args:
            span: The span.

        Raises:
            Error: If the stage or the source is not valid, or the span ends
                before its start.
        """
        if not span.stage.is_valid():
            raise Error("A stage of sleep must be one of the 6 stages")
        self._require_record(span.time, span.source)
        self.sleep.append(span)

    def sorted_samples(self, signal: Signal) raises -> List[Sample]:
        """Return the samples of a signal in the order of their start.

        Args:
            signal: The signal.

        Returns:
            A copy of the samples, the earliest first.

        Raises:
            Error: If the signal is not valid.
        """
        require_signal(signal)

        def before(a: Sample, b: Sample) -> Bool:
            return a.start < b.start

        var out = self.samples[signal.value].copy()
        sort(out, before)
        return out^

    def source_order(self) -> List[Int]:
        """Return the sources with the best one first.

        Returns:
            Each Apple Watch, and then the other sources, each in the order
            that it was added. A watch is on the wrist when a phone is on a
            table.
        """
        var out = List[Int]()
        for watch in [True, False]:  # pragma: no branch
            for k in range(len(self.sources)):
                if self.sources[k].is_watch == watch:
                    out.append(k)
        return out^
