# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Four habits that a watch measures, and the hazard of death that goes with
each.

- `Habit` names one: steps, exercise, sleep time or sleep regularity.
- `habit_facts` gives its name, its unit, its goal and its source.
- `habit_hazard` gives the hazard at a value, with its 95% interval.
- `Habits` holds the habits of a person, and `habits_of` reads them from the
  records.

The hazards come from these studies. All of them follow groups of adults for
years, and all but the exercise come from devices on the body:

- Steps: 15 cohorts with 47,471 adults (Paluch and others, Lancet Public
  Health 7, 2022). The curve is flat above about 8000 steps from the age of
  60, and above about 10,000 before it.
- Exercise: 661,137 adults over 14 years (Arem and others, JAMA Internal
  Medicine 175, 2015). They wrote down their own exercise. A minute of
  vigorous exercise counts as two.
- Sleep: 60,977 adults with a device on the wrist (Windred and others, Sleep
  47, 2024). Each of the two hazards of sleep is adjusted for the other.

Between two points of a study the hazard is a straight line, and outside them
it stays the same. So no goal goes beyond what the studies saw.

These are associations. A person who is ill walks less, and this raises the
hazard of few steps. The studies try to adjust for it. The result is not a
forecast for one person, and not medical advice.
"""

from extensions.health.daily import daily_totals
from extensions.health.heart import (
    HeartReserve,
    NEAR_MAXIMAL,
    VIGOROUS,
    zone_times,
)
from extensions.health.instant import Day
from extensions.health.records import HealthData
from extensions.health.signals import EXERCISE_TIME, HEART_RATE, STEPS
from extensions.health.sleep import (
    HOUR64,
    Night,
    mean_sleep,
    nights,
    sleep_regularity,
)
from std.math import isfinite
from units.si import Duration64, MINUTE64, YEAR64

comptime HABITS = 4
"""The number of habits."""
comptime _OLDER = 60.0


@fieldwise_init
struct Habit(Equatable, ImplicitlyCopyable, Writable):
    """One habit."""

    var value: Int
    """The number of the habit, from 0 to 3."""

    def is_valid(self) -> Bool:
        """Return True if this names a habit.

        Returns:
            Whether the value is from 0 to 3.
        """
        return 0 <= self.value < HABITS


comptime STEP_COUNT = Habit(0)
"""The steps of a day."""
comptime EXERCISE = Habit(1)
"""The minutes of moderate exercise in a week."""
comptime SLEEP_TIME = Habit(2)
"""The hours asleep in a night."""
comptime SLEEP_REGULARITY = Habit(3)
"""The Sleep Regularity Index."""


def require_habit(habit: Habit) raises:
    """Refuse a value that is not a habit.

    Args:
        habit: The habit.

    Raises:
        Error: If the habit is not valid.
    """
    if not habit.is_valid():
        raise Error("A habit must be one of the 4 habits")


def _require_adult(age: Duration64) raises:
    """Refuse the age of a child."""
    if not (18 <= age.to(YEAR64) <= 100):
        raise Error("The age of an adult must be from 18 to 100 years")


@fieldwise_init
struct HabitFacts(ImplicitlyCopyable):
    """What a habit is."""

    var name: String
    """The name in lower case."""
    var unit: String
    """The unit of its value."""
    var goal: Float64
    """The value of least hazard. A higher one adds nothing that the studies
    can see."""
    var source: String
    """The study of its hazard."""


def habit_facts(habit: Habit, age: Duration64) raises -> HabitFacts:
    """Return the name, the unit, the goal and the source of a habit.

    Args:
        habit: The habit.
        age: The age, from 18 to 100 years. The goal of the steps is 10,000
            before the age of 60, and 8000 from it.

    Returns:
        The facts.

    Raises:
        Error: If the habit is not valid or the age is out of range.
    """
    require_habit(habit)
    _require_adult(age)
    if habit == STEP_COUNT:
        var goal = 8000.0 if age.to(YEAR64) >= _OLDER else 10000.0
        return HabitFacts("steps", "steps/day", goal, "Paluch and others, 2022")
    if habit == EXERCISE:
        # The top of the range of the World Health Organization, 2020.
        return HabitFacts(
            "moderate exercise", "min/week", 300, "Arem and others, 2015"
        )
    if habit == SLEEP_TIME:
        return HabitFacts(
            "sleep time", "h/night", 7.28, "Windred and others, 2024"
        )
    return HabitFacts(
        "sleep regularity", "SRI", 89.8, "Windred and others, 2024"
    )


@fieldwise_init
struct HabitHazard(ImplicitlyCopyable, Movable):
    """The hazard of death at a value of a habit."""

    var ratio: Float64
    """The hazard over that of the lowest group of the study."""
    var low: Float64
    """The low end of the 95% interval."""
    var high: Float64
    """The high end."""


@fieldwise_init
struct _Point(ImplicitlyCopyable, Movable):
    """One group of a study."""

    var at: Float64
    var ratio: Float64
    var low: Float64
    var high: Float64


def _points(habit: Habit) -> List[_Point]:
    """Return the groups of the study of a habit."""
    if habit == STEP_COUNT:
        return [
            _Point(3553, 1, 1, 1),
            _Point(5801, 0.60, 0.51, 0.71),
            _Point(7842, 0.55, 0.49, 0.62),
            _Point(10901, 0.47, 0.39, 0.57),
        ]
    if habit == EXERCISE:
        # The middle of each group: 7.5 MET-hours are 150 minutes.
        return [
            _Point(0, 1, 1, 1),
            _Point(75, 0.80, 0.78, 0.82),
            _Point(225, 0.69, 0.67, 0.70),
            _Point(375, 0.63, 0.62, 0.65),
            _Point(625, 0.61, 0.59, 0.62),
        ]
    if habit == SLEEP_TIME:
        return [
            _Point(5.54, 1, 1, 1),
            _Point(6.34, 0.88, 0.75, 1.04),
            _Point(6.82, 0.90, 0.77, 1.07),
            _Point(7.28, 0.84, 0.71, 0.99),
            _Point(7.94, 0.84, 0.71, 0.99),
        ]
    return [
        _Point(65.10, 1, 1, 1),
        _Point(75.62, 0.83, 0.71, 0.96),
        _Point(80.99, 0.78, 0.66, 0.92),
        _Point(85.22, 0.75, 0.64, 0.89),
        _Point(89.80, 0.74, 0.62, 0.89),
    ]


def habit_hazard(
    habit: Habit, value: Float64, age: Duration64
) raises -> HabitHazard:
    """Return the hazard of death at a value of a habit.

    Args:
        habit: The habit.
        value: The value, in the unit of `habit_facts`. 0 or more, except for
            the regularity.
        age: The age, from 18 to 100 years.

    Returns:
        The hazard over that of the lowest group of the study, which has 3553
        steps, no exercise, 5.54 hours of sleep or an index of 65.1. The
        steps count up to their goal.

    Raises:
        Error: If the habit is not valid, or the value or the age is out of
            range.
    """
    var goal = habit_facts(habit, age).goal
    _require_value(habit, value)
    var x = min(value, goal) if habit == STEP_COUNT else value
    var points = _points(habit)
    var last = len(points) - 1
    if x <= points[0].at:
        return HabitHazard(1, 1, 1)
    for k in range(1, last + 1):  # pragma: no branch
        var a = points[k - 1]
        var b = points[k]
        if x < b.at:
            var t = (x - a.at) / (b.at - a.at)
            return HabitHazard(
                a.ratio + t * (b.ratio - a.ratio),
                a.low + t * (b.low - a.low),
                a.high + t * (b.high - a.high),
            )
    return HabitHazard(points[last].ratio, points[last].low, points[last].high)


def _require_value(habit: Habit, value: Float64) raises:
    """Refuse a value that no habit can have."""
    var least = -100.0 if habit == SLEEP_REGULARITY else 0.0
    if not (value >= least) or not isfinite(value):
        raise Error("The value of this habit is out of range")
    if habit == SLEEP_REGULARITY and value > 100:
        raise Error("An index of regularity must be from -100 to 100")
    if habit == SLEEP_TIME and value > 24:
        raise Error("A night has at most 24 hours of sleep")


struct Habits(Copyable, Movable):
    """The habits of a person. Each one is known or not."""

    var values: List[Optional[Float64]]
    """The value of each habit, in the unit of `habit_facts`."""

    def __init__(out self):
        """Create habits that are not known."""
        self.values = List[Optional[Float64]](length=HABITS, fill=None)

    def value(self, habit: Habit) raises -> Optional[Float64]:
        """Return the value of a habit.

        Args:
            habit: The habit.

        Returns:
            The value, or nothing when it is not known.

        Raises:
            Error: If the habit is not valid.
        """
        require_habit(habit)
        return self.values[habit.value]

    def set_value(mut self, habit: Habit, value: Float64) raises:
        """Set the value of a habit.

        Args:
            habit: The habit.
            value: The value, in the unit of `habit_facts`.

        Raises:
            Error: If the habit is not valid or the value is out of range.
        """
        require_habit(habit)
        _require_value(habit, value)
        self.values[habit.value] = value

    def toward_goals(
        self, age: Duration64, share: Float64 = 1.0
    ) raises -> Habits:
        """Return habits that are a part of the way to the goals.

        Args:
            age: The age, from 18 to 100 years.
            share: How much of the way to go, from 0 to 1. A small share
                gives a first step that a person can take now.

        Returns:
            The new habits. A habit that is past its goal stays. A habit that
            is not known stays so.

        Raises:
            Error: If the age or the share is out of range.
        """
        if not (0 <= share <= 1):
            raise Error("A share of the way must be from 0 to 1")
        var out = Habits()
        for k in range(HABITS):  # pragma: no branch
            var goal = habit_facts(Habit(k), age).goal
            if self.values[k]:
                var now = self.values[k].value()
                out.values[k] = now + share * max(goal - now, 0.0)
        return out^


def habits_of(
    data: HealthData,
    order: List[Int],
    last: Day,
    days: Int = 28,
    reserve: Optional[HeartReserve] = None,
) raises -> Habits:
    """Return the habits of a person over some days.

    - The steps are the mean of the days that have steps.
    - The exercise is that of the green ring, over the same days. With the
      range of the heart rate, each minute of a workout in the two hard zones
      counts once more.
    - The sleep is the mean of the nights that have sleep.

    Args:
        data: The records.
        order: The sources to use, the best one first. See
            `HealthData.source_order`.
        last: The last day. Take a full day, and not the day of the export.
        days: The number of days, from 7.
        reserve: The range of the heart rate, to find vigorous exercise.

    Returns:
        The habits. One with too few days is not known: 4 days of steps, 4
        nights of sleep, and 5 pairs of nights for the regularity.

    Raises:
        Error: If there are fewer than 7 days, or the order of the sources is
            not valid.
    """
    if days < 7:
        raise Error("Habits need 7 days or more")
    var first = last.plus(1 - days)
    var out = Habits()
    var steps = daily_totals(data, STEPS, order)
    var mean = steps.mean_between(first, last)
    if mean:
        out.set_value(STEP_COUNT, mean.value())
    if mean and len(data.samples[EXERCISE_TIME.value]) > 0:
        var worn = 0
        for day in steps.days:  # pragma: no branch
            worn += 1 if first <= day <= last else 0
        var green = daily_totals(data, EXERCISE_TIME, order)
        var total = 0.0
        for k in range(len(green.days)):  # pragma: no branch
            if first <= green.days[k] <= last:
                total += green.values[k]
        if reserve:
            var rates = data.sorted_samples(HEART_RATE)
            for workout in data.workouts:
                if first <= workout.start.day() <= last:
                    var times = zone_times(
                        rates, workout.start, workout.end, reserve.value()
                    )
                    total += times[VIGOROUS.value].to(MINUTE64)
                    total += times[NEAR_MAXIMAL.value].to(MINUTE64)
        out.set_value(EXERCISE, total / Float64(worn) * 7)
    var sleep = List[Night]()
    for night in nights(data, order):
        if first <= night.day <= last:
            sleep.append(night.copy())
    var time = mean_sleep(sleep, first, last)
    if time:
        out.set_value(SLEEP_TIME, time.value().to(HOUR64))
    var regularity = sleep_regularity(sleep)
    if regularity:
        out.set_value(SLEEP_REGULARITY, regularity.value())
    return out^
