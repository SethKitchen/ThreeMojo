# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Period life tables, and the years of life that a change of hazard gives.

- `LifeTable` holds the chance of death in each year of age.
- `us_life_table` gives the tables of the United States for 2024.
- `LifeTable.expectancy` gives the mean years left at an age.
- `LifeTable.changed_expectancy` gives them when the hazard changes by a
  ratio, in full or over some years.

The hazard is constant within a year of age, so a chance of death q has the
hazard -ln(1 - q). A ratio multiplies the hazard, not the chance.

A period table applies the death rates of one year to a whole life. It is
not a forecast of the life of a person born now.
"""

from extensions.humanoid.sex import FEMALE, Sex
from std.math import exp, isfinite, log
from units.si import Duration64, YEAR64


@fieldwise_init
struct TableEnd(Equatable, ImplicitlyCopyable, Writable):
    """What a life table does at its last age."""

    var value: Int
    """0 to close the table, 1 to leave it open."""

    def is_valid(self) -> Bool:
        """Return True if this names one of the two ends.

        Returns:
            Whether the value is 0 or 1.
        """
        return 0 <= self.value <= 1


comptime CLOSED_END = TableEnd(0)
"""No year after the last age counts. This caps the gain of a large change."""
comptime OPEN_END = TableEnd(1)
"""Those who reach the last age live on at its constant hazard."""


struct LifeTable(Copyable, Movable):
    """The chance of death in each year of age."""

    var deaths: List[Float64]
    """The chance of death between age k and k + 1, for each k from 0."""
    var tail: Duration64
    """The mean time left at the last age, after the last chance."""

    def __init__(out self, var deaths: List[Float64], tail: Duration64) raises:
        """Create a table.

        Args:
            deaths: The chance of death in each year from age 0, each in
                (0, 1). One or more.
            tail: The mean time left at the age after them. Positive and
                finite.

        Raises:
            Error: If the list is empty, or a chance or the time is out of
                range.
        """
        if len(deaths) == 0:
            raise Error("A life table needs a year of age")
        for k in range(len(deaths)):  # pragma: no branch
            if not (deaths[k] > 0 and deaths[k] < 1):
                raise Error("A chance of death must be between 0 and 1")
        var years = tail.to(YEAR64)
        if not (years > 0) or not isfinite(years):
            raise Error("The time after a life table must be positive")
        self.deaths = deaths^
        self.tail = tail

    def hazard(self, age: Int) raises -> Float64:
        """Return the hazard of death in a year of age.

        Args:
            age: The age in whole years, below the last age.

        Returns:
            The hazard in deaths per person-year, `-ln(1 - q)`.

        Raises:
            Error: If the table has no such age.
        """
        self._require_age(age)
        return -log(1.0 - self.deaths[age])

    def _require_age(self, age: Int) raises:
        """Refuse an age outside the table."""
        if age < 0 or age >= len(self.deaths):
            raise Error("The life table has no such age")

    def expectancy(self, age: Int, end: TableEnd) raises -> Duration64:
        """Return the mean time left at an age.

        Args:
            age: The age in whole years.
            end: What happens at the last age.

        Returns:
            The life expectancy at the age.

        Raises:
            Error: If the age or the end is out of range.
        """
        return self.changed_expectancy(age, 1.0, Duration64(0), end)

    def changed_expectancy(
        self, age: Int, ratio: Float64, delay: Duration64, end: TableEnd
    ) raises -> Duration64:
        """Return the mean time left when the hazard changes at an age.

        The effect grows in a straight line from the age to the end of the
        delay. Each year of age uses the effect at its middle.

        Args:
            age: The age in whole years at the change.
            ratio: The hazard after the full effect, over the hazard of the
                table. Positive and finite.
            delay: The time to the full effect, 0 or more and finite.
            end: What happens at the last age.

        Returns:
            The life expectancy at the age, with the change.

        Raises:
            Error: If an argument is out of range.
        """
        self._require_age(age)
        if not end.is_valid():
            raise Error("The end of a life table must be open or closed")
        if not (ratio > 0) or not isfinite(ratio):
            raise Error("A hazard ratio must be positive and finite")
        var years = delay.to(YEAR64)
        if not (years >= 0) or not isfinite(years):
            raise Error("A delay must be 0 or more and finite")
        var alive = 1.0
        var total = 0.0
        for k in range(age, len(self.deaths)):  # pragma: no branch
            var hazard = self.hazard(k) * effect_at(
                ratio, Float64(k - age) + 0.5, years
            )
            var stay = exp(-hazard)
            total += alive * (1.0 - stay) / hazard
            alive *= stay
        if end == OPEN_END:
            var last = Float64(len(self.deaths) - age)
            total += (
                alive * self.tail.to(YEAR64) / effect_at(ratio, last, years)
            )
        return Duration64(total, YEAR64)


def effect_at(ratio: Float64, years: Float64, delay: Float64) -> Float64:
    """Return the hazard ratio some time after a change.

    Args:
        ratio: The ratio at the full effect.
        years: The time since the change, in years.
        delay: The time to the full effect, in years.

    Returns:
        `1 + (ratio - 1) years / delay` before the delay, and the ratio
        after it.
    """
    if years >= delay:
        return ratio
    return 1.0 + (ratio - 1.0) * years / delay


# The deaths in each year of age, among a million people who reach it.
comptime _MALE_DEATHS = (
    "5886 444 289 239 177 161 149 137 122 104 92 100 146 237 358 488 "
    "612 727 831 926 1028 1131 1217 1278 1322 1360 1407 1470 1556 1657 "
    "1759 1856 1949 2040 2133 2229 2334 2448 2574 2706 2855 3010 3152 "
    "3275 3395 3529 3703 3928 4209 4533 4894 5279 5680 6100 6559 7039 "
    "7582 8254 9068 9968 10888 11794 12706 13641 14627 15689 16983 "
    "18174 19493 20850 22217 23870 25771 27815 30162 32905 35853 38564 "
    "43719 48014 53909 59306 66965 73424 82267 90583 100272 112582 "
    "126066 140756 156662 173770 192044 211415 231786 253029 274988 "
    "297481 320310 343262"
)
comptime _FEMALE_DEATHS = (
    "5161 356 229 170 155 134 122 113 107 104 104 111 127 153 186 223 "
    "259 293 323 352 384 418 448 471 491 510 535 574 629 696 767 834 "
    "899 960 1021 1087 1159 1238 1323 1413 1512 1617 1719 1818 1922 "
    "2041 2182 2341 2514 2702 2909 3139 3387 3658 3962 4287 4653 5094 "
    "5611 6175 6751 7328 7922 8548 9222 9963 10839 11666 12552 13498 "
    "14470 15649 17112 18741 20826 23080 25764 28037 32269 35463 40007 "
    "44761 50473 56333 62861 70216 79436 89684 101026 113521 127213 "
    "142133 158288 175666 194222 213884 234549 256081 278317 301068"
)


def us_life_table(sex: Sex) raises -> LifeTable:
    """Return the period life table of the United States for 2024.

    The source is Arias, Xu and Tejada-Vera, "United States Life Tables,
    2024", National Vital Statistics Reports 75(5), National Center for
    Health Statistics, 2026: Table 2 for males and Table 3 for females. It
    is a work of the US government, in the public domain.

    Args:
        sex: The sex.

    Returns:
        The table, with the ages 0 to 99 and the time left at 100.

    Raises:
        Error: If the sex is not valid.
    """
    if not sex.is_valid():
        raise Error("A life table needs a valid sex")
    var female = sex == FEMALE
    var counts = String(_FEMALE_DEATHS if female else _MALE_DEATHS)
    var tail = 6759.0 / 2966.0 if female else 2369.0 / 1170.0
    var deaths = List[Float64]()
    for count in counts.split(" "):  # pragma: no branch
        deaths.append(atof(String(count)) * 1e-6)
    return LifeTable(deaths^, Duration64(tail, YEAR64))
