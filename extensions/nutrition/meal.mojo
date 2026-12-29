# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The path of the glucose of a meal through the stomach and the intestine.

- `MealGut` holds the rates of a person. `average_adult_gut` gives the mean
  of the ten virtual adults of a type 1 diabetes simulator.
- `simulate_meal` integrates the glucose in the stomach and the intestine,
  and its rate of appearance in the blood.

The model is that of Dalla Man, Camilleri and Cobelli, "A system model of
oral glucose absorption: validation on gold standard data", IEEE
Transactions on Biomedical Engineering 53, 2006. The stomach has a solid and
a liquid part, and the intestine is one compartment:

    dS1/dt = meal - k_max S1
    dS2/dt = k_max S1 - k(S) S2       S = S1 + S2
    dQ/dt = k(S) S2 - k_abs Q
    appearance = f k_abs Q

The stomach empties at the rate k_max when it is full, slower when it is
half full, and faster again when it is almost empty:

    k(S) = k_min + (k_max - k_min) / 2
           (tanh(5 (S - b D) / (2 D (1 - b))) - tanh(5 (S - d D) / (2 D d)) + 2)

with D the glucose of the meal. The model holds glucose only: it has no
protein, fat, fiber, enzymes or hormones.
"""

from extensions.nutrition.foods import GRAM64
from std.math import floor, isfinite, tanh
from units.si import (
    Duration64,
    Frequency64,
    MINUTE64,
    Mass64,
    PER_MINUTE64,
)

comptime MAX_MEAL_STEPS = 100000
"""The most steps of one meal."""

comptime _State = SIMD[DType.float64, 4]


struct MealGut(Copyable, Movable):
    """The rates of a stomach and an intestine."""

    var fastest: Frequency64
    """The largest rate of gastric emptying, k_max. It also grinds."""
    var slowest: Frequency64
    """The smallest rate of gastric emptying, k_min."""
    var absorption: Frequency64
    """The rate of absorption from the intestine, k_abs."""
    var upper: Float64
    """The share of the meal in the stomach where the emptying slows, b."""
    var lower: Float64
    """The share where it speeds up again, d."""
    var absorbed: Float64
    """The share of the glucose that reaches the blood, f."""

    def __init__(
        out self,
        fastest: Frequency64,
        slowest: Frequency64,
        absorption: Frequency64,
        upper: Float64,
        lower: Float64,
        absorbed: Float64,
    ) raises:
        """Create a gut.

        Args:
            fastest: The largest rate of gastric emptying.
            slowest: The smallest one, above 0 and at most the largest.
            absorption: The rate of absorption. Positive.
            upper: The share where the emptying slows, below 1.
            lower: The share where it speeds up again, above 0 and below
                `upper`.
            absorbed: The share that reaches the blood, in (0, 1].

        Raises:
            Error: If a rate or a share is out of range.
        """
        if not (slowest.value > 0 and slowest.value <= fastest.value):
            raise Error("The rates of gastric emptying are out of order")
        if not (absorption.value > 0) or not isfinite(
            absorption.value + fastest.value
        ):
            raise Error("The rates of a gut must be positive and finite")
        if not (lower > 0 and lower < upper and upper < 1):
            raise Error("The shares of a stomach must rise between 0 and 1")
        if not (absorbed > 0 and absorbed <= 1):
            raise Error("The absorbed share must be in (0, 1]")
        self.fastest = fastest
        self.slowest = slowest
        self.absorption = absorption
        self.upper = upper
        self.lower = lower
        self.absorbed = absorbed


def average_adult_gut() raises -> MealGut:
    """Return the mean gut of ten virtual adults.

    The rates are the means over the patients `adult#001` to `adult#010` of
    the parameter file of simglucose (Jinyu Xie, MIT license), an open
    version of the UVA/Padova type 1 diabetes simulator of 2008.

    Returns:
        The gut.

    Raises:
        Error: Never.
    """
    return MealGut(
        Frequency64(0.0387181342, PER_MINUTE64),
        Frequency64(0.007393148, PER_MINUTE64),
        Frequency64(0.2096546441, PER_MINUTE64),
        0.7851297241,
        0.1790655502,
        0.9,
    )


struct MealHistory(Copyable, Movable):
    """The glucose of a meal at each step."""

    var times: List[Duration64]
    """The time of each record, from the first bite."""
    var stomach: List[Float64]
    """The glucose in the stomach, in grams."""
    var intestine: List[Float64]
    """The glucose in the intestine, in grams."""
    var appearance: List[Float64]
    """The glucose that enters the blood, in grams a minute."""
    var absorbed: List[Float64]
    """The glucose that has entered the blood since the start, in grams."""

    def __init__(out self):
        """Create an empty history."""
        self.times = List[Duration64]()
        self.stomach = List[Float64]()
        self.intestine = List[Float64]()
        self.appearance = List[Float64]()
        self.absorbed = List[Float64]()

    def peak(self) raises -> Tuple[Duration64, Float64]:
        """Return the largest rate of appearance and its time.

        Returns:
            The time of the first record with the largest rate, and the rate
            in grams a minute.

        Raises:
            Error: If the history has no record.
        """
        if len(self.times) == 0:
            raise Error("A meal with no record has no peak")
        var best = 0
        for k in range(1, len(self.times)):  # pragma: no branch
            if self.appearance[k] > self.appearance[best]:
                best = k
        return (self.times[best], self.appearance[best])


def _emptying(gut: MealGut, stomach: Float64, meal: Float64) -> Float64:
    """Return the rate of gastric emptying in one minute."""
    var fast = gut.fastest.to(PER_MINUTE64)
    var slow = gut.slowest.to(PER_MINUTE64)
    var share = stomach / meal
    var full = tanh(2.5 * (share - gut.upper) / (1.0 - gut.upper))
    var empty = tanh(2.5 * (share - gut.lower) / gut.lower)
    return slow + 0.5 * (fast - slow) * (full - empty + 2.0)


def _rates(
    gut: MealGut, state: _State, meal: Float64, eaten: Float64
) -> _State:
    """Return the change in one minute of the solid, the liquid, the
    intestine and the absorbed glucose."""
    var ground = gut.fastest.to(PER_MINUTE64) * state[0]
    var emptied = _emptying(gut, state[0] + state[1], meal) * state[1]
    var taken = gut.absorption.to(PER_MINUTE64) * state[2]
    return _State(
        eaten - ground, ground - emptied, emptied - taken, gut.absorbed * taken
    )


def simulate_meal(
    gut: MealGut,
    glucose: Mass64,
    eating: Duration64,
    step: Duration64,
    end: Duration64,
) raises -> MealHistory:
    """Follow the glucose of one meal.

    The classical Runge-Kutta method integrates the model in equal steps.
    The meal is eaten at an even speed, over a whole number of steps.

    Args:
        gut: The gut.
        glucose: The glucose that the carbohydrate of the meal gives, above
            0 and at most 1 kg.
        eating: The time to eat the meal, at least one step and at most the
            end.
        step: The time step, at most 5 minutes. It is adjusted so that
            equal steps reach the end.
        end: The end time.

    Returns:
        The glucose at each step, from 0 to the end.

    Raises:
        Error: If an argument is out of range, or there would be more than
            100000 steps.
    """
    var meal = glucose.to(GRAM64)
    if not (meal > 0 and meal <= 1000):
        raise Error("The glucose of a meal must be above 0 and at most 1 kg")
    var h = step.to(MINUTE64)
    var minutes = end.to(MINUTE64)
    if not (h > 0 and h <= 5):
        raise Error("A step must be above 0 and at most 5 minutes")
    if not (minutes > 0 and minutes / h <= Float64(MAX_MEAL_STEPS)):
        raise Error("A meal takes from 1 to 100000 steps")
    if not (eating >= step and eating <= end):
        raise Error("The eating time must be from one step to the end")
    var steps = max(1, Int(floor(minutes / h + 0.5)))
    h = minutes / Float64(steps)
    var bites = max(1, Int(floor(eating.to(MINUTE64) / h + 0.5)))
    var speed = meal / (Float64(bites) * h)
    var state = _State(0.0)
    var out = MealHistory()
    for k in range(steps + 1):  # pragma: no branch
        out.times.append(Duration64(Float64(k) * h, MINUTE64))
        out.stomach.append(state[0] + state[1])
        out.intestine.append(state[2])
        out.appearance.append(
            gut.absorbed * gut.absorption.to(PER_MINUTE64) * state[2]
        )
        out.absorbed.append(state[3])
        var eaten = speed if k < bites else 0.0
        var k1 = _rates(gut, state, meal, eaten)
        var k2 = _rates(gut, state + 0.5 * h * k1, meal, eaten)
        var k3 = _rates(gut, state + 0.5 * h * k2, meal, eaten)
        var k4 = _rates(gut, state + h * k3, meal, eaten)
        state += h / 6.0 * (k1 + 2.0 * k2 + 2.0 * k3 + k4)
    return out^
