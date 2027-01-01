# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Days and moments, as the Health app of Apple writes them.

- `Day` is a date of the calendar, and counts from 1970-01-01.
- `Instant` is a second in time with the offset of its local clock.
- `parse_day` reads `2026-01-05`, and `parse_instant` reads
  `2026-01-05 07:12:33 -0600`.

The day of a moment is the day on its own clock. So a walk at 23:30 in
Chicago counts for that evening, and not for the next day in UTC.
"""

from units.si import Duration64

comptime SECONDS_IN_DAY = 86400
"""The seconds of a day on the clock."""
comptime _FIRST_DAY = -25567
comptime _LAST_DAY = 84005
comptime _DAYS_IN_ERA = 146097


@fieldwise_init
struct Day(Comparable, ImplicitlyCopyable, Writable):
    """A date of the Gregorian calendar."""

    var value: Int
    """The days since 1970-01-01."""

    def is_valid(self) -> Bool:
        """Return True if the year is from 1900 to 2199.

        Returns:
            Whether the day is in the range that this module holds.
        """
        return _FIRST_DAY <= self.value <= _LAST_DAY

    def __lt__(self, other: Self) -> Bool:
        """Return True if this day is before another one.

        Args:
            other: The other day.

        Returns:
            Whether this day is earlier.
        """
        return self.value < other.value

    def plus(self, days: Int) -> Day:
        """Return a day some days later.

        Args:
            days: The days, negative for an earlier day.

        Returns:
            The other day.
        """
        return Day(self.value + days)

    def calendar(self) -> Tuple[Int, Int, Int]:
        """Return the year, the month and the day of the month.

        Returns:
            The three numbers. The month and the day start from 1.
        """
        # Count from 0000-03-01, so that a leap day ends its year. The
        # method is that of Hinnant, "chrono-Compatible Low-Level Date
        # Algorithms".
        var shifted = self.value + 719468
        var era = shifted // _DAYS_IN_ERA
        var of_era = shifted - era * _DAYS_IN_ERA
        var year_of_era = (
            of_era - of_era // 1460 + of_era // 36524 - of_era // 146096
        ) // 365
        var of_year = of_era - (
            365 * year_of_era + year_of_era // 4 - year_of_era // 100
        )
        var turn = (5 * of_year + 2) // 153
        var month = (turn + 2) % 12 + 1
        var year = year_of_era + era * 400 + (1 if month <= 2 else 0)
        return (year, month, of_year - (153 * turn + 2) // 5 + 1)

    def text(self) -> String:
        """Return the day as `2026-01-05`.

        Returns:
            The text, with the year first.
        """
        var parts = self.calendar()
        return String(
            parts[0],
            "-0" if parts[1] < 10 else "-",
            parts[1],
            "-0" if parts[2] < 10 else "-",
            parts[2],
        )

    def weekday(self) -> Int:
        """Return the day of the week.

        Returns:
            0 for Monday to 6 for Sunday.
        """
        return (self.value + 3) % 7


def calendar_day(year: Int, month: Int, day: Int) raises -> Day:
    """Return the day of a date.

    Args:
        year: The year, from 1900 to 2199.
        month: The month, from 1.
        day: The day of the month, from 1.

    Returns:
        The day.

    Raises:
        Error: If the calendar has no such date, or the year is out of range.
    """
    var shifted = year - 1 if month <= 2 else year
    var era = shifted // 400
    var year_of_era = shifted - era * 400
    var of_year = (153 * ((month + 9) % 12) + 2) // 5 + day - 1
    var of_era = (
        year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + of_year
    )
    var out = Day(era * _DAYS_IN_ERA + of_era - 719468)
    # A date such as February 30 gives a day with another date.
    var back = out.calendar()
    if not out.is_valid() or back[0] != year or back[1] != month:
        raise Error("The calendar has no such date from 1900 to 2199")
    return out


@fieldwise_init
struct Instant(Comparable, ImplicitlyCopyable, Writable):
    """A second in time, with the offset of the local clock."""

    var seconds: Int
    """The seconds since 1970-01-01 00:00:00 UTC."""
    var offset: Int
    """The seconds that the local clock is ahead of UTC."""

    def __lt__(self, other: Self) -> Bool:
        """Return True if this moment is before another one.

        Args:
            other: The other moment.

        Returns:
            Whether this moment is earlier, on any clock.
        """
        return self.seconds < other.seconds

    def __eq__(self, other: Self) -> Bool:
        """Return True if two moments are the same second.

        Args:
            other: The other moment.

        Returns:
            Whether the seconds agree. The clocks can differ.
        """
        return self.seconds == other.seconds

    def local(self) -> Int:
        """Return the seconds on the local clock since 1970-01-01.

        Returns:
            The seconds in UTC plus the offset.
        """
        return self.seconds + self.offset

    def day(self) -> Day:
        """Return the day on the local clock.

        Returns:
            The day.
        """
        return Day(self.local() // SECONDS_IN_DAY)

    def clock(self) -> Duration64:
        """Return the time since midnight on the local clock.

        Returns:
            The time, from 0 to one day.
        """
        return Duration64(Float64(self.local() % SECONDS_IN_DAY))

    def until(self, later: Instant) -> Duration64:
        """Return the time to another moment.

        Args:
            later: The other moment.

        Returns:
            The time, negative when the other moment is earlier.
        """
        return Duration64(Float64(later.seconds - self.seconds))


def _digits(text: Span[UInt8, _], first: Int, count: Int) raises -> Int:
    """Return the number that some digits write."""
    var out = 0
    for k in range(first, first + count):  # pragma: no branch
        var digit = Int(text[k]) - 48
        if digit < 0 or digit > 9:
            raise Error("A date needs digits")
        out = 10 * out + digit
    return out


def _require_byte(text: Span[UInt8, _], at: Int, byte: Int) raises:
    """Refuse a date that has the wrong mark between two numbers."""
    if Int(text[at]) != byte:
        raise Error("A date needs a mark between its numbers")


def parse_day(text: Span[UInt8, _]) raises -> Day:
    """Return the day of a text such as `2026-01-05`.

    Args:
        text: The bytes. All after the tenth is left out.

    Returns:
        The day.

    Raises:
        Error: If the text is not a date from 1900 to 2199.
    """
    if len(text) < 10:
        raise Error("A date is too short")
    _require_byte(text, 4, 45)
    _require_byte(text, 7, 45)
    return calendar_day(
        _digits(text, 0, 4), _digits(text, 5, 2), _digits(text, 8, 2)
    )


def parse_instant(text: Span[UInt8, _]) raises -> Instant:
    """Return the moment of a text such as `2026-01-05 07:12:33 -0600`.

    Args:
        text: The bytes, 25 of them.

    Returns:
        The moment, with the offset of the text.

    Raises:
        Error: If the text is not a date, a time and an offset.
    """
    if len(text) != 25:
        raise Error("A moment needs a date, a time and an offset")
    var day = parse_day(text)
    _require_byte(text, 10, 32)
    _require_byte(text, 13, 58)
    _require_byte(text, 16, 58)
    _require_byte(text, 19, 32)
    var hour = _digits(text, 11, 2)
    var minute = _digits(text, 14, 2)
    var second = _digits(text, 17, 2)
    if max(hour - 23, max(minute, second) - 59) > 0:
        raise Error("A time of day is from 00:00:00 to 23:59:59")
    var offset = _digits(text, 21, 2) * 3600 + _digits(text, 23, 2) * 60
    if text[20] == 45:
        offset = -offset
    else:
        _require_byte(text, 20, 43)
    var local = day.value * SECONDS_IN_DAY + hour * 3600 + minute * 60 + second
    return Instant(local - offset, offset)
