# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The blood pressure at home, and how much each change of habits lowers it.

- `home_pressure` gives the mean of the readings of some days.
- `pressure_level` names its level, by the guideline of 2025 of the American
  Heart Association and the American College of Cardiology.
- `weight_drop`, `sodium_drop`, `potassium_drop`, `dash_drop`,
  `training_drop` and `alcohol_drop` give what the trials of one change saw.
- `together` joins them, and stops at what a trial of all of them saw.

Each drop is the mean of a group of people in trials that lasted some weeks or
months:

- Weight: 25 trials (Neter and others, Hypertension 42, 2003).
- Sodium: 85 trials (Filippini and others, Circulation 143, 2021).
- Potassium: 22 trials (Aburto and others, BMJ 346, 2013). The drop is full
  from 30 mmol more in a day (Filippini and others, Journal of the American
  Heart Association 9, 2020).
- DASH diet: 30 trials (Filippou and others, Advances in Nutrition 11, 2020).
- Training: 270 trials (Edwards and others, British Journal of Sports
  Medicine 57, 2023).
- Alcohol: 36 trials (Roerecke and others, Lancet Public Health 2, 2017).
- All together: the ENCORE trial (Blumenthal and others, Archives of Internal
  Medicine 170, 2010).

One person can differ. This is not medical advice. A person who takes a drug
for the blood pressure must not change it without a physician, and some drugs
and a weak kidney make more potassium dangerous.
"""

from extensions.health.instant import Day
from extensions.health.records import HealthData, Sample
from extensions.health.signals import DIASTOLIC, SYSTOLIC
from extensions.nutrition.dash import DASH_PARTS, MEAN_DASH_SCORE
from extensions.nutrition.foods import GRAM64, KILOGRAM64
from std.math import isfinite
from units.quantity import Unit
from units.si import Mass64, Pressure64

comptime MMHG64 = Unit[-1, 1, -2, 0, 0, DType.float64](133.322387415, "mmHg")
"""A millimeter of mercury."""
comptime PRESSURE_LEVELS = 5
"""The number of levels of blood pressure."""
comptime TRAININGS = 5
"""The number of kinds of training."""
comptime LEAST_PRESSURE_DAYS = 3
"""The fewest days of readings for a mean at home. 7 is better."""
comptime DRINK = Mass64(12, GRAM64)
"""The alcohol of a drink in the trials."""
comptime _SODIUM_STEP = 2.299
comptime _POTASSIUM_STEP = 1.17295


@fieldwise_init
struct PressureLevel(Comparable, ImplicitlyCopyable, Writable):
    """How high a blood pressure is."""

    var value: Int
    """The number of the level, from 0 to 4. A higher one is worse."""

    def is_valid(self) -> Bool:
        """Return True if this names a level.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < PRESSURE_LEVELS

    def __lt__(self, other: Self) -> Bool:
        """Return True if this level is below another one.

        Args:
            other: The other level.

        Returns:
            Whether this level is lower.
        """
        return self.value < other.value


comptime NORMAL_PRESSURE = PressureLevel(0)
"""Below 120 and below 80 mmHg."""
comptime ELEVATED_PRESSURE = PressureLevel(1)
"""From 120 to 129 and below 80 mmHg."""
comptime STAGE_ONE = PressureLevel(2)
"""From 130 to 139, or from 80 to 89 mmHg."""
comptime STAGE_TWO = PressureLevel(3)
"""From 140, or from 90 mmHg."""
comptime SEVERE_PRESSURE = PressureLevel(4)
"""Above 180, or above 120 mmHg. It needs care at once, and with chest pain,
short breath, weakness, or a change of speech or sight, an ambulance."""


def level_name(level: PressureLevel) raises -> String:
    """Return the name of a level.

    Args:
        level: The level.

    Returns:
        The name in lower case.

    Raises:
        Error: If the level is not valid.
    """
    if not level.is_valid():
        raise Error("A level of blood pressure must be one of the 5 levels")
    var names: List[String] = [
        "normal",
        "elevated",
        "stage 1 hypertension",
        "stage 2 hypertension",
        "severe hypertension",
    ]
    return names[level.value]


struct BloodPressure(ImplicitlyCopyable, Movable):
    """A reading, or a mean of readings."""

    var systolic: Pressure64
    """The pressure while the heart beats, the first number."""
    var diastolic: Pressure64
    """The pressure between two beats, the second number."""

    def __init__(out self, systolic: Pressure64, diastolic: Pressure64) raises:
        """Keep a blood pressure.

        Args:
            systolic: The first number, from 50 to 300 mmHg.
            diastolic: The second number, from 20 mmHg to below the first.

        Raises:
            Error: If a pressure is out of range.
        """
        if not (50 <= systolic.to(MMHG64) <= 300):
            raise Error("A systolic pressure must be from 50 to 300 mmHg")
        if not (20 <= diastolic.to(MMHG64) < systolic.to(MMHG64)):
            raise Error("A diastolic pressure must be from 20 to the systolic")
        self.systolic = systolic
        self.diastolic = diastolic


def pressure_level(pressure: BloodPressure) -> PressureLevel:
    """Return the level of a blood pressure.

    Args:
        pressure: A mean of two readings or more. One reading is not enough
            to name a level, unless it is severe.

    Returns:
        The level of the worse of the two numbers.
    """
    # A mean of whole readings can be a hair off a limit in pascals.
    var systolic = pressure.systolic.to(MMHG64) + 1e-9
    var diastolic = pressure.diastolic.to(MMHG64) + 1e-9
    if systolic > 180 + 1e-6 or diastolic > 120 + 1e-6:
        return SEVERE_PRESSURE
    if systolic >= 140 or diastolic >= 90:
        return STAGE_TWO
    if systolic >= 130 or diastolic >= 80:
        return STAGE_ONE
    return ELEVATED_PRESSURE if systolic >= 120 else NORMAL_PRESSURE


@fieldwise_init
struct HomePressure(ImplicitlyCopyable, Movable):
    """The mean of the readings of some days at home."""

    var pressure: BloodPressure
    """The mean."""
    var days: Int
    """The number of days with a reading, and the first day too."""
    var readings: Int
    """The number of readings in the mean."""

    def is_enough(self) -> Bool:
        """Return True if the readings are enough to name a level.

        Returns:
            Whether there are 3 days or more, and two readings for each day
            of the mean.
        """
        return self.days >= LEAST_PRESSURE_DAYS and self.readings >= 2 * (
            self.days - 1
        )


def home_pressure(
    data: HealthData, first: Day, last: Day
) raises -> Optional[HomePressure]:
    """Return the mean blood pressure of some days at home.

    The usual advice is two readings in the morning and two in the evening,
    for 7 days. The first day does not count, because its readings are often
    high (Shimbo and others, Annals of Internal Medicine 163, 2015).

    Args:
        data: The records.
        first: The first day.
        last: The last day, which counts too.

    Returns:
        The mean. With readings on 3 days or more, it leaves out the first
        of them. Nothing when no day has a pair of a systolic and a diastolic
        reading at the same time.

    Raises:
        Error: If the days are not in order, or the mean is out of range.
    """
    if last < first:
        raise Error("A mean blood pressure needs days in order")
    var upper = data.sorted_samples(SYSTOLIC)
    var lower = data.sorted_samples(DIASTOLIC)
    var pairs = List[Tuple[Day, Float64, Float64]]()
    var days = 0
    var at = 0
    for one in upper:
        while at < len(lower) and lower[at].start < one.start:
            at += 1
        if at == len(lower):
            break
        var day = one.start.day()
        if lower[at].start == one.start and first <= day <= last:
            if len(pairs) == 0 or pairs[len(pairs) - 1][0] < day:
                days += 1
            pairs.append((day, one.value, lower[at].value))
            at += 1
    if days == 0:
        return None
    var systolic = 0.0
    var diastolic = 0.0
    var count = 0
    for pair in pairs:  # pragma: no branch
        if days >= LEAST_PRESSURE_DAYS and not (pairs[0][0] < pair[0]):
            continue
        systolic += pair[1]
        diastolic += pair[2]
        count += 1
    return HomePressure(
        BloodPressure(
            Pressure64(systolic / Float64(count), MMHG64),
            Pressure64(diastolic / Float64(count), MMHG64),
        ),
        days,
        count,
    )


@fieldwise_init
struct PressureDrop(ImplicitlyCopyable, Movable):
    """How much a change lowers the blood pressure."""

    var systolic: Pressure64
    """The drop of the first number, 0 or more."""
    var diastolic: Pressure64
    """The drop of the second number, 0 or more."""


def _drop(
    systolic: Float64, diastolic: Float64, share: Float64
) -> PressureDrop:
    """Return a share of a drop in mmHg."""
    return PressureDrop(
        Pressure64(systolic * share, MMHG64),
        Pressure64(diastolic * share, MMHG64),
    )


def _require_amount(value: Float64, name: String) raises:
    """Refuse a change that is negative or not finite."""
    if not (value >= 0) or not isfinite(value):
        raise Error(name, " must be finite and not negative")


def weight_drop(loss: Mass64) raises -> PressureDrop:
    """Return the drop of the blood pressure with a loss of weight.

    Args:
        loss: The weight to lose, 0 or more. The mean loss of the trials was
            5 kg, and the answer stops growing at 15 kg.

    Returns:
        1.05 and 0.92 mmHg for each kilogram.

    Raises:
        Error: If the loss is negative or not finite.
    """
    _require_amount(loss.value, "A loss of weight")
    return _drop(1.05, 0.92, min(loss.to(KILOGRAM64), 15.0))


def sodium_drop(less: Mass64, raised: Bool) raises -> PressureDrop:
    """Return the drop of the blood pressure with less sodium.

    Args:
        less: How much less sodium in a day, 0 or more. 1 g of sodium is
            2.5 g of salt.
        raised: Whether the person has hypertension now.

    Returns:
        6.50 and 3.00 mmHg for each 100 mmol (2.3 g) less, or 2.30 and 0.80
        mmHg for a person with a normal pressure.

    Raises:
        Error: If the amount is negative or not finite.
    """
    _require_amount(less.value, "A cut of sodium")
    var share = less.to(GRAM64) / _SODIUM_STEP
    return _drop(6.5, 3.0, share) if raised else _drop(2.3, 0.8, share)


def potassium_drop(more: Mass64, raised: Bool) raises -> PressureDrop:
    """Return the drop of the blood pressure with more potassium from food.

    More potassium is dangerous with a weak kidney, and with some drugs: ACE
    inhibitors, ARBs and potassium-sparing diuretics. Ask a physician first.

    Args:
        more: How much more potassium in a day, 0 or more.
        raised: Whether the person has hypertension now.

    Returns:
        5.32 and 3.10 mmHg from 30 mmol (1.2 g) more, and a part of it below
        that. 0 for a person with a normal pressure, where the trials saw no
        drop.

    Raises:
        Error: If the amount is negative or not finite.
    """
    _require_amount(more.value, "A rise of potassium")
    if not raised:
        return _drop(0, 0, 0)
    return _drop(5.32, 3.1, min(more.to(GRAM64) / _POTASSIUM_STEP, 1.0))


def dash_drop(score: Float64, goal: Float64) raises -> PressureDrop:
    """Return the drop of the blood pressure with a diet closer to DASH.

    The trials compared DASH with the usual diet of the people. So the drop
    is full from the mean score of adults with hypertension to the full
    score, and in proportion between them. This proportion is an assumption
    of this package. The score holds the sodium and the potassium, so do not
    add their drops to this one.

    Args:
        score: The `dash_score` of the diet now, from 0 to 9.
        goal: The score after the change, from `score` to 9.

    Returns:
        Up to 3.2 and 2.5 mmHg.

    Raises:
        Error: If the scores are out of range or not in order.
    """
    if not (0 <= score <= goal <= DASH_PARTS):
        raise Error("Two DASH scores must be in order and from 0 to 9")
    var whole = Float64(DASH_PARTS) - MEAN_DASH_SCORE
    return _drop(3.2, 2.5, min((goal - score) / whole, 1.0))


@fieldwise_init
struct Training(Equatable, ImplicitlyCopyable, Writable):
    """One kind of training."""

    var value: Int
    """The number of the kind, from 0 to 4."""

    def is_valid(self) -> Bool:
        """Return True if this names a kind of training.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < TRAININGS


comptime AEROBIC_TRAINING = Training(0)
"""Brisk walks, runs, rides and swims."""
comptime STRENGTH_TRAINING = Training(1)
"""Weights that move."""
comptime MIXED_TRAINING = Training(2)
"""Both of these."""
comptime INTERVAL_TRAINING = Training(3)
"""Short hard efforts with rests."""
comptime HOLD_TRAINING = Training(4)
"""Isometric holds, such as a wall sit: 4 holds of 2 minutes with rests, on 3
days a week."""


def training_drop(training: Training) raises -> PressureDrop:
    """Return the drop of the blood pressure with a kind of training.

    The trials had people with no training of this kind before, and lasted 2
    weeks or more.

    Args:
        training: The kind.

    Returns:
        From 4.08 to 8.24 mmHg, and from 2.50 to 4.00 mmHg.

    Raises:
        Error: If the kind is not valid.
    """
    if not training.is_valid():
        raise Error("A training must be one of the 5 kinds")
    var upper: List[Float64] = [4.49, 4.55, 6.04, 4.08, 8.24]
    var lower: List[Float64] = [2.53, 3.04, 2.54, 2.5, 4]
    return _drop(upper[training.value], lower[training.value], 1)


def alcohol_drop(alcohol: Mass64) raises -> PressureDrop:
    """Return the drop of the blood pressure when a person stops to drink.

    Args:
        alcohol: The alcohol of a day now, 0 or more. `DRINK` is 12 g.

    Returns:
        Nothing up to 2 drinks in a day, 1.18 and 1.09 mmHg from 3, 3.00 and
        1.88 from 4 or 5, and 5.50 and 3.97 from 6 or more. It is a straight
        line between these points.

    Raises:
        Error: If the amount is negative or not finite.
    """
    _require_amount(alcohol.value, "The alcohol of a day")
    var drinks = alcohol.value / DRINK.value
    var at: List[Float64] = [2, 3, 4.5, 6]
    var upper: List[Float64] = [0, 1.18, 3, 5.5]
    var lower: List[Float64] = [0, 1.09, 1.88, 3.97]
    if drinks <= at[0]:
        return _drop(0, 0, 0)
    for k in range(1, 4):
        if drinks < at[k]:
            var t = (drinks - at[k - 1]) / (at[k] - at[k - 1])
            return _drop(
                upper[k - 1] + t * (upper[k] - upper[k - 1]),
                lower[k - 1] + t * (lower[k] - lower[k - 1]),
                1,
            )
    return _drop(upper[3], lower[3], 1)


def together(drops: List[PressureDrop]) -> PressureDrop:
    """Return the drop of some changes at the same time.

    The changes overlap: a better diet also lowers the weight. In the ENCORE
    trial, people with a high blood pressure changed to DASH, trained and lost
    weight. Their pressure fell 16.1 and 9.9 mmHg in 4 months, and that of the
    people with no change 3.4 and 3.8 mmHg. So no sum here goes beyond the
    difference, 12.7 and 6.1 mmHg.

    Args:
        drops: The drop of each change.

    Returns:
        The sum, or the drop of the trial when the sum is larger.
    """
    var systolic = 0.0
    var diastolic = 0.0
    for drop in drops:
        systolic += drop.systolic.to(MMHG64)
        diastolic += drop.diastolic.to(MMHG64)
    return _drop(min(systolic, 12.7), min(diastolic, 6.1), 1)
