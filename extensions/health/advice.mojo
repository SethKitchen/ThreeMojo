# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What to change first: habits of a watch and foods of a plate in one list.

- `advise` ranks the changes by the years of life that go with each.
- `combined_gain` gives the years of all the changes together.

Each change has a hazard before it and after it. The hazards of the food
groups come from `foods` of `extensions.nutrition`, and those of the habits
from `habits`. `change_interval` of `longevity` turns them into years with
the same life table, the same delay and the same kind of interval. So a walk
and a plate of beans have one scale.

The hazards of changes multiply. This needs care where two of them measure
one thing:

- Steps and exercise overlap, because a brisk walk counts in both. The
  combined gain takes only the stronger one.
- Sleep time and sleep regularity are each adjusted for the other, so both
  count.
- Activity and diet act apart from each other in a cohort of 346,627 adults
  (Ding and others, British Journal of Sports Medicine 56, 2022), so both
  count.

A check from outside: in 59,078 adults with a device on the wrist, the best
third of sleep, exercise and diet had a hazard of 0.36 (0.26 to 0.50) over the
worst third (Stamatakis and others, BMC Medicine 23:111, 2025). The best
exercise and sleep time here have 0.51 over the worst, and 0.26 with the
change from `typical_western_diet` to `feasible_diet`. So the product is at
the strong end of that interval. A `strength` of `ChangeModel` below 1 gives a
careful estimate.

The years are those of a population, and the hazards are associations. They
rank what is worth a change. They do not tell how long one person lives, and
they are not medical advice. A person with a disease or a drug needs the
advice of a physician first.
"""

from extensions.health.habits import (
    EXERCISE,
    HABITS,
    Habit,
    Habits,
    STEP_COUNT,
    habit_facts,
    habit_hazard,
)
from extensions.nutrition.foods import (
    Diet,
    FOOD_GROUPS,
    FoodGroup,
    FoodHazard,
    GRAM64,
    food_hazard,
    food_name,
)
from extensions.nutrition.life_table import LifeTable
from extensions.nutrition.longevity import (
    ChangeModel,
    HazardChange,
    LifeGain,
    change_interval,
    food_changes,
)
from extensions.numerics.order import descending_order
from units.si import Duration64, YEAR64


@fieldwise_init
struct Advice(Copyable, Movable):
    """One change, and what goes with it."""

    var name: String
    """What to change, such as `steps` or `legumes`."""
    var unit: String
    """The unit of the two values."""
    var now: Float64
    """The value now."""
    var goal: Float64
    """The value after the change."""
    var ratio: Float64
    """The hazard after the change over the hazard now."""
    var life: LifeGain
    """The gain of this change alone, with its 95% interval."""


def _habit_change(
    habit: Habit, now: Float64, goal: Float64, age: Duration64
) raises -> HazardChange:
    """Return the hazard of a habit before and after a change."""
    var before = habit_hazard(habit, now, age)
    var after = habit_hazard(habit, goal, age)
    return HazardChange(
        FoodHazard(before.ratio, 0.5 * (before.high - before.low)),
        FoodHazard(after.ratio, 0.5 * (after.high - after.low)),
    )


def _ratio(change: HazardChange) -> Float64:
    """Return the hazard after a change over the hazard before it."""
    return change.after.ratio / change.before.ratio


def advise(
    table: LifeTable,
    age: Int,
    habits: Habits,
    goals: Habits,
    before: Diet,
    after: Diet,
    model: ChangeModel,
    draws: Int,
    seed: UInt64,
) raises -> List[Advice]:
    """Return the changes that go with a longer life, the largest gain first.

    Args:
        table: The life table. See `us_life_table`.
        age: The age in whole years, from 18.
        habits: The habits now. See `habits_of`.
        goals: The habits after the change. See `Habits.toward_goals`.
        before: The diet now.
        after: The diet after the change, such as `feasible_diet` or
            `optimal_diet`.
        model: How a change acts.
        draws: The number of draws of each interval, from 2 to 100000.
        seed: The seed of the draws, not 0.

    Returns:
        One entry for each habit that is known in both and for each food
        group, if its change lowers the hazard. The gains do not add up. See
        `combined_gain`.

    Raises:
        Error: If an argument is out of range.
    """
    var years = Duration64(Float64(age), YEAR64)
    var found = List[Advice]()
    var keys = List[Float64]()

    def add(
        name: String,
        unit: String,
        now: Float64,
        goal: Float64,
        change: HazardChange,
    ) raises {mut found, mut keys, imm}:
        if _ratio(change) >= 1:
            return
        var life = change_interval(table, age, [change], model, draws, seed)
        keys.append(life.gain.to(YEAR64))
        found.append(Advice(name, unit, now, goal, _ratio(change), life))

    for k in range(HABITS):  # pragma: no branch
        var now = habits.values[k]
        var goal = goals.values[k]
        if now and goal:
            var facts = habit_facts(Habit(k), years)
            add(
                facts.name,
                facts.unit,
                now.value(),
                goal.value(),
                _habit_change(Habit(k), now.value(), goal.value(), years),
            )
    for k in range(FOOD_GROUPS):  # pragma: no branch
        var group = FoodGroup(k)
        var now = before.intake(group)
        var goal = after.intake(group)
        add(
            food_name(group),
            "g/day",
            now.to(GRAM64),
            goal.to(GRAM64),
            HazardChange(food_hazard(group, now), food_hazard(group, goal)),
        )
    var out = List[Advice]()
    for k in descending_order(keys):
        out.append(found[k].copy())
    return out^


def combined_gain(
    table: LifeTable,
    age: Int,
    habits: Habits,
    goals: Habits,
    before: Diet,
    after: Diet,
    model: ChangeModel,
    draws: Int,
    seed: UInt64,
) raises -> LifeGain:
    """Return the gain of all the changes together.

    Args:
        table: The life table.
        age: The age in whole years, from 18.
        habits: The habits now.
        goals: The habits after the change.
        before: The diet now.
        after: The diet after the change.
        model: How a change acts. A strength below 1 allows for overlap.
        draws: The number of draws, from 2 to 100000.
        seed: The seed of the draws, not 0.

    Returns:
        The gain with its 95% interval. It is less than the sum of the gains
        of `advise`. Of steps and exercise, only the stronger change counts.

    Raises:
        Error: If an argument is out of range.
    """
    var years = Duration64(Float64(age), YEAR64)
    var changes = food_changes(before, after)
    var moving = List[HazardChange]()
    for k in range(HABITS):  # pragma: no branch
        var now = habits.values[k]
        var goal = goals.values[k]
        if not now or not goal:
            continue
        var change = _habit_change(Habit(k), now.value(), goal.value(), years)
        if Habit(k) == STEP_COUNT or Habit(k) == EXERCISE:
            moving.append(change)
        else:
            changes.append(change)
    if len(moving) == 2 and _ratio(moving[1]) < _ratio(moving[0]):
        moving.swap_elements(0, 1)
    if len(moving) > 0:
        changes.append(moving[0])
    return change_interval(table, age, changes, model, draws, seed)
