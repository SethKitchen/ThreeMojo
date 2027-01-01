# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Reads `export.xml`, the file that the Health app of an iPhone exports.

- `read_health_export(path)` reads the zip file of the iPhone, or the
  `export.xml` from it. It reads `export.xml` in parts, so an export of many
  gigabytes needs memory only for the records that it keeps. A zip file needs
  memory for all the text.
- `parse_health_export(text)` reads a text.
- `HealthReader` takes the bytes as they come, such as from a network.

In the Health app, tap the picture of the profile, and then tap Export All
Health Data. The result is a zip file, and `export.xml` is in it. The reader
does not expand the other files of the zip file, such as the routes.

The reader takes the elements `Me`, `Record`, `Workout`,
`WorkoutStatistics` and `ActivitySummary`. It skips all the text before
`<HealthData`, because some versions of iOS write a DTD that is not
well-formed. It takes the first of two attributes with one name, because iOS
16 writes `startDate` twice. A strict XML parser refuses both.

A record inside a `Correlation` is skipped. The Health app writes the same
record again outside it.

The reader leaves out a record that it cannot read, such as one with an
unknown unit, and counts it in `HealthData.refused`. It raises an error when
the file ends too soon.
"""

from core.binary import little_endian_u32
from extensions.health.instant import Instant, parse_day, parse_instant
from extensions.health.records import (
    ASLEEP,
    AWAKE,
    CORE_SLEEP,
    DEEP_SLEEP,
    DayRings,
    HealthData,
    IN_BED,
    REM_SLEEP,
    Sample,
    SleepSpan,
    SleepStage,
    Workout,
)
from extensions.health.signals import (
    SIGNALS,
    Signal,
    UnitChange,
    all_signal_facts,
    require_signal,
    unit_change,
)
from extensions.humanoid.sex import FEMALE, MALE, Sex
from loaders.zip import unzip
from std.math import isfinite
from units.si import (
    Duration64,
    Energy64,
    Frequency64,
    Length64,
    MINUTE64,
    PER_MINUTE64,
)

comptime READ_BYTES = 4194304
"""The size of each part that `read_health_export` reads."""
comptime EXPORT_NAME = "export.xml"
"""The file with the records in the zip file of an iPhone."""
comptime MAX_EXPORT_BYTES = 8589934592
"""The largest `export.xml` that a zip file can hold: 8 GiB."""
comptime MAX_EXPORT_FILES = 1048576
"""The most files in the zip file. Each workout outdoors has a route file."""
comptime _ZIP = 0x04034B50
comptime _ROOT = "<HealthData"
comptime _QUANTITY = "HKQuantityTypeIdentifier"
comptime _SLEEP = "HKCategoryTypeIdentifierSleepAnalysis"
comptime _STAGE = "HKCategoryValueSleepAnalysis"
comptime _WORKOUT = "HKWorkoutActivityType"
comptime _LESS = 60
comptime _MORE = 62
comptime _SLASH = 47
comptime _EQUALS = 61
comptime _SPACE = 32
comptime _BANG = 33


def _same(text: Span[UInt8, _], word: StringSpan) -> Bool:
    """Return whether bytes write a word."""
    return text == word.as_bytes()


def _find(text: Span[UInt8, _], word: StringSpan, start: Int) -> Int:
    """Return where a word starts in bytes, or -1."""
    var size = word.byte_length()
    for at in range(start, len(text) - size + 1):
        if text[at] == word.as_bytes()[0] and _same(text[at : at + size], word):
            return at
    return -1


def _text(bytes: Span[UInt8, _]) -> String:
    """Return the text of an attribute, with its entities replaced."""
    var out = String(StringSpan(unsafe_from_utf8=bytes))
    if "&" not in out:
        return out^
    return (
        out.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", '"')
        .replace("&apos;", "'")
        .replace("&amp;", "&")
    )


def _number(bytes: Span[UInt8, _]) raises -> Float64:
    """Return the finite number that an attribute writes."""
    var out = atof(StringSpan(unsafe_from_utf8=bytes))
    if not isfinite(out):
        raise Error("A number of a record must be finite")
    return out


@fieldwise_init
struct _Field(ImplicitlyCopyable):
    """Where the name and the value of an attribute are in a tag."""

    var name: Int
    var name_end: Int
    var value: Int
    var value_end: Int


struct _Recent(Movable):
    """The last text that was looked up, and what it gave.

    Records of one type, one source and one unit come in long runs. So most
    lookups find the last text again.
    """

    var text: List[UInt8]
    var index: Int

    def __init__(out self):
        """Create a memory of nothing."""
        self.text = List[UInt8]()
        self.index = -1

    def holds(self, bytes: Span[UInt8, _]) -> Bool:
        """Return whether the last text was this one."""
        return Span(self.text) == bytes

    def keep(mut self, bytes: Span[UInt8, _], index: Int):
        """Keep a text and what it gives."""
        self.text = List[UInt8](bytes)
        self.index = index


struct HealthReader(Movable):
    """Reads the export of the Health app from parts of any size."""

    var _data: HealthData
    var _rest: List[UInt8]
    var _fields: List[_Field]
    var _wanted: List[Bool]
    var _names: Dict[String, Int]
    var _units: List[String]
    var _changes: List[UnitChange]
    var _change_of: Dict[String, Int]
    var _signal: _Recent
    var _unit: _Recent
    var _source: _Recent
    var _started: Bool
    var _ended: Bool
    var _in_correlation: Bool
    var _in_workout: Bool

    def __init__(out self, signals: List[Signal] = []) raises:
        """Create a reader.

        Args:
            signals: The signals to keep. An empty list keeps all of them.
                The heart rate has the most samples by far.

        Raises:
            Error: If a signal is not valid.
        """
        var wanted = List[Bool](length=SIGNALS, fill=len(signals) == 0)
        for signal in signals:
            require_signal(signal)
            wanted[signal.value] = True
        var names = Dict[String, Int]()
        var units = List[String]()
        var facts = all_signal_facts()
        for k in range(SIGNALS):  # pragma: no branch
            names[facts[k].identifier] = k
            units.append(facts[k].unit)
        self._data = HealthData()
        self._rest = List[UInt8]()
        self._fields = List[_Field]()
        self._wanted = wanted^
        self._names = names^
        self._units = units^
        self._changes = List[UnitChange]()
        self._change_of = Dict[String, Int]()
        self._signal = _Recent()
        self._unit = _Recent()
        self._source = _Recent()
        self._started = False
        self._ended = False
        self._in_correlation = False
        self._in_workout = False

    def feed(mut self, bytes: Span[UInt8, _]) raises:
        """Read the next part of the export.

        Args:
            bytes: The bytes. A part can end anywhere, also inside a tag.

        Raises:
            Error: Never for a record. A record that cannot be read is
                counted.
        """
        var text = List[UInt8]()
        swap(text, self._rest)
        text.extend(bytes)
        var read = self._read_tags(Span(text))
        self._rest = List[UInt8](Span(text)[read:])

    def finish(deinit self) raises -> HealthData:
        """Return the records after the last part.

        Returns:
            The records.

        Raises:
            Error: If the bytes were not an export of the Health app, or they
                ended too soon.
        """
        if not self._started:
            raise Error("This is not an export of the Health app")
        if not self._ended:
            raise Error("The export of the Health app ends too soon")
        return self._data^

    def _read_tags(mut self, text: Span[UInt8, _]) raises -> Int:
        """Read the whole tags of some bytes, and return where they end."""
        var at = 0
        if not self._started:
            at = _find(text, _ROOT, 0)
            if at < 0:
                # The end of the bytes can hold the start of the name.
                return max(len(text) - String(_ROOT).byte_length(), 0)
            self._started = True
        while True:
            while at < len(text) and Int(text[at]) != _LESS:
                at += 1
            var end = self._tag_end(text, at)
            if end < 0:
                return at
            self._read_tag(text[at + 1 : end])
            at = end + 1

    def _tag_end(mut self, text: Span[UInt8, _], start: Int) -> Int:
        """Find the attributes of a tag and the `>` at its end, or -1."""
        self._fields.clear()
        if start + 1 >= len(text):
            return -1
        if Int(text[start + 1]) == _BANG:
            var end = _find(text, "-->", start)
            return end + 2 if end >= 0 else -1
        var at = start + 1
        var word = at
        while at < len(text):
            var byte = Int(text[at])
            if byte == _MORE:
                return at
            if byte <= _SPACE:
                word = at + 1
            elif byte == _EQUALS:
                var name_end = at
                at += 1
                if at >= len(text):
                    return -1
                var quote = text[at]
                at += 1
                var value = at
                while at < len(text) and text[at] != quote:
                    at += 1
                self._fields.append(
                    _Field(
                        word - start - 1,
                        name_end - start - 1,
                        value - start - 1,
                        at - start - 1,
                    )
                )
            at += 1
        return -1

    def _get[
        o: ImmOrigin
    ](self, tag: Span[UInt8, o], name: StringSpan) -> Span[UInt8, o]:
        """Return the value of an attribute, or no bytes."""
        for field in self._fields:
            if _same(tag[field.name : field.name_end], name):
                return tag[field.value : field.value_end]
        return tag[0:0]

    def _read_tag(mut self, tag: Span[UInt8, _]) raises:
        """Read one tag, without its `<` and `>`."""
        var end = 0
        while end < len(tag) and Int(tag[end]) > _SPACE:
            end += 1
        var name = tag[0:end]
        if _same(name, "Record"):
            if not self._in_correlation:
                try:
                    self._record(tag)
                except:
                    self._data.refused += 1
        elif _same(name, "WorkoutStatistics"):
            if self._in_workout:
                try:
                    self._statistics(tag)
                except:
                    self._data.refused += 1
        elif _same(name, "Workout"):
            self._in_workout = True
            try:
                self._workout(tag)
            except:
                self._in_workout = False
                self._data.refused += 1
        elif _same(name, "/Workout"):
            self._in_workout = False
        elif _same(name, "Correlation"):
            self._in_correlation = Int(tag[len(tag) - 1]) != _SLASH
        elif _same(name, "/Correlation"):
            self._in_correlation = False
        elif _same(name, "ActivitySummary"):
            try:
                self._rings(tag)
            except:
                self._data.refused += 1
        elif _same(name, "Me"):
            self._me(tag)
        elif _same(name, "/HealthData"):
            self._ended = True

    def _source_of(mut self, tag: Span[UInt8, _]) -> Int:
        """Return the index of the source of a record."""
        var name = self._get(tag, "sourceName")
        if not self._source.holds(name):
            # A watch can have any name. Its device still says what it is.
            var watch = (
                _find(name, "Watch", 0) >= 0
                or _find(self._get(tag, "device"), "Watch", 0) >= 0
            )
            self._source.keep(name, self._data.add_source(_text(name), watch))
        return self._source.index

    def _convert(
        mut self, tag: Span[UInt8, _], value: StringSpan, unit: String
    ) raises -> Float64:
        """Return a number of a tag in a unit."""
        var written = self._get(tag, "unit")
        # The two units together name a change.
        var key = List[UInt8](written)
        key.append(10)
        key.extend(unit.as_bytes())
        if not self._unit.holds(key):
            var name = String(StringSpan(unsafe_from_utf8=Span(key)))
            if name not in self._change_of:
                self._changes.append(unit_change(_text(written), unit))
                self._change_of[name] = len(self._changes) - 1
            self._unit.keep(key, self._change_of[name])
        return self._changes[self._unit.index].apply(
            _number(self._get(tag, value))
        )

    def _record(mut self, tag: Span[UInt8, _]) raises:
        """Read a `Record`."""
        var kind = self._get(tag, "type")
        if not self._signal.holds(kind):
            self._signal.keep(kind, self._names.get(_text(kind), -1))
        var signal = self._signal.index
        if signal < 0:
            if _same(kind, _SLEEP):
                self._sleep(tag)
            return
        if not self._wanted[signal]:
            return
        var start = parse_instant(self._get(tag, "startDate"))
        var end = parse_instant(self._get(tag, "endDate"))
        var unit = self._units[signal]
        var value = self._convert(tag, "value", unit)
        self._data.add_sample(
            Signal(signal),
            Sample(start, start.until(end), value, self._source_of(tag)),
        )

    def _sleep(mut self, tag: Span[UInt8, _]) raises:
        """Read a `Record` of sleep."""
        var start = parse_instant(self._get(tag, "startDate"))
        var end = parse_instant(self._get(tag, "endDate"))
        self._data.add_sleep(
            SleepSpan(
                start,
                start.until(end),
                _stage(self._get(tag, "value")),
                self._source_of(tag),
            )
        )

    def _workout(mut self, tag: Span[UInt8, _]) raises:
        """Read a `Workout`."""
        var kind = _text(self._get(tag, "workoutActivityType"))
        var start = parse_instant(self._get(tag, "startDate"))
        var end = parse_instant(self._get(tag, "endDate"))
        if end < start:
            raise Error("A workout must not end before its start")
        var unit = _text(self._get(tag, "durationUnit"))
        var minutes = unit_change(unit, "min").apply(
            _number(self._get(tag, "duration"))
        )
        # Exports before iOS 16 have the totals here. Later ones have them in
        # the `WorkoutStatistics` inside the workout.
        var energy = self._total(tag, "totalEnergyBurned", "J")
        var distance = self._total(tag, "totalDistance", "m")
        self._data.workouts.append(
            Workout(
                String(kind.removeprefix(_WORKOUT)),
                start,
                end,
                Duration64(minutes, MINUTE64),
                Energy64(energy),
                Length64(distance),
                Frequency64(0),
                Frequency64(0),
                self._source_of(tag),
            )
        )
        if Int(tag[len(tag) - 1]) == _SLASH:
            self._in_workout = False

    def _total(
        self, tag: Span[UInt8, _], name: String, unit: String
    ) raises -> Float64:
        """Return a total of a workout, or 0 when the tag has none."""
        var value = self._get(tag, name)
        if len(value) == 0:
            return 0
        var written = _text(self._get(tag, name + "Unit"))
        return unit_change(written, unit).apply(_number(value))

    def _statistics(mut self, tag: Span[UInt8, _]) raises:
        """Read the `WorkoutStatistics` of the last workout."""
        var kind = _text(self._get(tag, "type")).removeprefix(_QUANTITY)
        var last = len(self._data.workouts) - 1
        if kind == "ActiveEnergyBurned":
            var joules = self._convert(tag, "sum", "J")
            self._data.workouts[last].energy = Energy64(joules)
        elif kind.startswith("Distance"):
            var meters = self._convert(tag, "sum", "m")
            self._data.workouts[last].distance = Length64(meters)
        elif kind == "HeartRate":
            var mean = self._convert(tag, "average", "count/min")
            var top = self._convert(tag, "maximum", "count/min")
            self._data.workouts[last].mean_rate = Frequency64(
                mean, PER_MINUTE64
            )
            self._data.workouts[last].top_rate = Frequency64(top, PER_MINUTE64)

    def _rings(mut self, tag: Span[UInt8, _]) raises:
        """Read an `ActivitySummary`."""
        var day = parse_day(self._get(tag, "dateComponents"))
        var unit = _text(self._get(tag, "activeEnergyBurnedUnit"))
        var joules = unit_change(unit, "J")
        self._data.rings.append(
            DayRings(
                day,
                Energy64(
                    joules.apply(_number(self._get(tag, "activeEnergyBurned")))
                ),
                Energy64(
                    joules.apply(
                        _number(self._get(tag, "activeEnergyBurnedGoal"))
                    )
                ),
                Duration64(
                    _number(self._get(tag, "appleExerciseTime")), MINUTE64
                ),
                Duration64(
                    _number(self._get(tag, "appleExerciseTimeGoal")), MINUTE64
                ),
                Int(_number(self._get(tag, "appleStandHours"))),
                Int(_number(self._get(tag, "appleStandHoursGoal"))),
            )
        )

    def _me(mut self, tag: Span[UInt8, _]):
        """Read the day of birth and the sex. The person can leave out both."""
        try:
            self._data.born = parse_day(
                self._get(tag, "HKCharacteristicTypeIdentifierDateOfBirth")
            )
        except:
            self._data.born = None
        var sex = self._get(tag, "HKCharacteristicTypeIdentifierBiologicalSex")
        if _same(sex, "HKBiologicalSexFemale"):
            self._data.sex = FEMALE
        elif _same(sex, "HKBiologicalSexMale"):
            self._data.sex = MALE


def _stage(value: Span[UInt8, _]) raises -> SleepStage:
    """Return the stage of sleep of a value of HealthKit."""
    var name = _text(value).removeprefix(_STAGE)
    if name == "InBed":
        return IN_BED
    if name == "Awake":
        return AWAKE
    if name == "AsleepCore":
        return CORE_SLEEP
    if name == "AsleepDeep":
        return DEEP_SLEEP
    if name == "AsleepREM":
        return REM_SLEEP
    # Before iOS 16 there was one stage, `Asleep`. It is now called
    # `AsleepUnspecified`.
    if name.startswith("Asleep"):
        return ASLEEP
    raise Error("This package does not know the stage of sleep ", name)


def parse_health_export(
    text: String, signals: List[Signal] = []
) raises -> HealthData:
    """Return the records of the text of an export.

    Args:
        text: The text of `export.xml`.
        signals: The signals to keep. An empty list keeps all of them.

    Returns:
        The records.

    Raises:
        Error: If a signal is not valid, or the text is not a whole export of
            the Health app.
    """
    var reader = HealthReader(signals)
    reader.feed(text.as_bytes())
    return reader^.finish()


def read_health_export(
    path: String, signals: List[Signal] = []
) raises -> HealthData:
    """Return the records of an export file.

    Args:
        path: The path of the zip file of an iPhone, or of `export.xml`.
        signals: The signals to keep. An empty list keeps all of them.

    Returns:
        The records.

    Raises:
        Error: If the file cannot be read, a signal is not valid, the file is
            not a whole export of the Health app, or the zip file does not
            hold one `export.xml`.
    """
    var reader = HealthReader(signals)
    with open(path, "r") as source:
        var part = source.read_bytes(READ_BYTES)
        if len(part) > 4 and little_endian_u32(part, 0) == _ZIP:
            part.extend(source.read_bytes())
            var files = unzip(
                part,
                max_entries=MAX_EXPORT_FILES,
                max_entry_bytes=MAX_EXPORT_BYTES,
                max_total_bytes=MAX_EXPORT_BYTES,
                only=EXPORT_NAME,
            )
            if len(files) != 1:
                raise Error("The zip file must hold one ", EXPORT_NAME)
            var text = Span(files[0].data)
            for start in range(0, len(text), READ_BYTES):
                reader.feed(text[start : min(start + READ_BYTES, len(text))])
            return reader^.finish()
        while len(part) > 0:
            reader.feed(part)
            part = source.read_bytes(READ_BYTES)
    return reader^.finish()
