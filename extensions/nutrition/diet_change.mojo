# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The smallest change of a diet that moves chosen metabolic fluxes.

- `FoodItem` holds a food: its present amount, its nutrients and its limits.
- `FluxTarget` holds a reaction to raise or to lower, and its weight.
- `optimize_diet` finds the change of the foods with the fewest points.

This is the nutrition algorithm of Weston and Thiele, "A nutrition algorithm
to optimize feed and medium composition using genome-scale metabolic
models", 2023, on foods as the Nutrition Toolbox of 2026 uses it. Each gram
of food added or removed costs points, and each unit of a target flux gains
points or costs them:

    points = sum(w (added + removed)) + sum(m w_t v_t)

with m = -1 for a flux to raise and 1 for one to lower. The answer has the
fewest points. A larger weight of a target allows a larger change of diet.

The network can take up a nutrient up to the amount in the foods, and need
not take up all of it. A nutrient that no food has keeps the bounds of its
exchange reaction, such as oxygen.

The answer says what the network can do, not what a body will do. The model
has no enzyme rates, no appetite and no limit of absorption. A result is a
hypothesis to test. This is original code: it shares no source with the
COBRA Toolbox.
"""

from extensions.numerics.linear_program import (
    LP_OPTIMAL,
    LinearProgram,
    LinearStatus,
    solve_linear_program,
)
from extensions.nutrition.foods import GRAM64, KILOJOULE64
from extensions.nutrition.metabolism import (
    FluxGoal,
    MetabolicNetwork,
    OPEN_FLUX,
    goal_cost,
)
from std.collections import Dict
from std.math import inf, isfinite
from units.si import Energy64, Mass64


struct FoodItem(Copyable, Movable):
    """A food that a diet can hold."""

    var name: String
    """The name."""
    var amount: Mass64
    """The amount in the present diet."""
    var most: Mass64
    """The most that the new diet can hold. It can be infinite."""
    var energy: Energy64
    """The energy in one gram."""
    var weight: Float64
    """The points of each gram added or removed."""
    var nutrients: List[String]
    """The name of each metabolite that the food has."""
    var contents: List[Float64]
    """The amount of each in one gram, in the flux unit of the network."""

    def __init__(
        out self,
        name: String,
        amount: Mass64,
        most: Mass64,
        energy: Energy64,
        weight: Float64 = 1.0,
    ) raises:
        """Create a food with no nutrient.

        Args:
            name: The name.
            amount: The amount in the present diet, 0 or more and finite.
            most: The most in the new diet, at least the present amount.
            energy: The energy in one gram, 0 or more and finite.
            weight: The points of each gram added or removed. 0 or more and
                finite.

        Raises:
            Error: If an amount, the energy or the weight is out of range.
        """
        if not (amount.value >= 0 and amount <= most):
            raise Error("The amount of a food must be from 0 to its most")
        if not isfinite(amount.value):
            raise Error("The amount of a food must be finite")
        if not (energy.value >= 0) or not isfinite(energy.value):
            raise Error("The energy of a food must be 0 or more and finite")
        if not (weight >= 0) or not isfinite(weight):
            raise Error("The weight of a food must be 0 or more and finite")
        self.name = name
        self.amount = amount
        self.most = most
        self.energy = energy
        self.weight = weight
        self.nutrients = List[String]()
        self.contents = List[Float64]()

    def add_nutrient(mut self, metabolite: String, content: Float64) raises:
        """Add a nutrient.

        Args:
            metabolite: The name of the metabolite in the network.
            content: The amount in one gram, 0 or more and finite.

        Raises:
            Error: If the content is out of range.
        """
        if not (content >= 0) or not isfinite(content):
            raise Error("The content of a food must be 0 or more and finite")
        self.nutrients.append(metabolite)
        self.contents.append(content)


struct FluxTarget(ImplicitlyCopyable, Movable):
    """A flux that a new diet must move."""

    var reaction: Int
    """The index of the reaction."""
    var goal: FluxGoal
    """Whether to raise or to lower the flux."""
    var weight: Float64
    """The points of one unit of flux."""

    def __init__(
        out self, reaction: Int, goal: FluxGoal, weight: Float64 = 1.0
    ) raises:
        """Create a target.

        Args:
            reaction: The index of the reaction.
            goal: Whether to raise or to lower the flux.
            weight: The points of one unit of flux. Positive and finite.

        Raises:
            Error: If the goal or the weight is out of range.
        """
        if not goal.is_valid():
            raise Error("A flux goal must be the most or the least")
        if not (weight > 0) or not isfinite(weight):
            raise Error("The weight of a target must be positive and finite")
        self.reaction = reaction
        self.goal = goal
        self.weight = weight


struct DietChange(Copyable, Movable):
    """The change of a diet with the fewest points."""

    var status: LinearStatus
    """How the search ended. The rest holds only for `LP_OPTIMAL`."""
    var points: Float64
    """The points: those of the foods and those of the targets."""
    var changes: List[Mass64]
    """The change of each food, below 0 for a food removed."""
    var fluxes: List[Float64]
    """The flux of each reaction of the network."""

    def __init__(out self, status: LinearStatus, points: Float64):
        """Create a change with no food.

        Args:
            status: How the search ended.
            points: The points.
        """
        self.status = status
        self.points = points
        self.changes = List[Mass64]()
        self.fluxes = List[Float64]()


def optimize_diet(
    network: MetabolicNetwork,
    foods: List[FoodItem],
    targets: List[FluxTarget],
    least_energy: Energy64 = Energy64(0),
    most_energy: Energy64 = Energy64(inf[DType.float64]()),
) raises -> DietChange:
    """Find the change of a diet that moves the targets for the fewest points.

    Args:
        network: The metabolic network. Each nutrient of a food must have an
            exchange reaction in it.
        foods: The foods of the present diet, and those that can be added
            with an amount of 0. One or more.
        targets: The fluxes to move. One or more.
        least_energy: The least energy of the new diet. Finite.
        most_energy: The most energy of the new diet. It can be infinite.

    Returns:
        The status, the points, the change of each food and the fluxes. The
        search is infeasible when no diet meets the bounds of the network.

    Raises:
        Error: If there is no food or no target, a nutrient has no exchange
            reaction, or an index or a bound is out of range.
    """
    if len(foods) == 0 or len(targets) == 0:
        raise Error("A diet change needs a food and a target")
    var program = LinearProgram()
    var first = network.add_to(program)
    for target in targets:  # pragma: no branch
        network.require_reaction(target.reaction)
        program.cost[first + target.reaction] += (
            goal_cost(target.goal) * target.weight
        )
    var exchange_of = Dict[Int, Int]()
    for exchange in network.exchanges():  # pragma: no branch
        exchange_of[exchange.metabolite] = exchange.reaction
    var supply_row = Dict[Int, Int]()
    var energy_row = program.add_row(0.0)
    var total = program.add_variable(
        least_energy.to(KILOJOULE64), most_energy.to(KILOJOULE64), 0.0
    )
    program.add_term(energy_row, total, -1.0)
    var added = List[Int]()
    var removed = List[Int]()
    for food in foods:  # pragma: no branch
        var grams = food.amount.to(GRAM64)
        var more = program.add_variable(
            0.0, food.most.to(GRAM64) - grams, food.weight
        )
        var less = program.add_variable(0.0, grams, food.weight)
        added.append(more)
        removed.append(less)
        var energy = food.energy.to(KILOJOULE64)
        program.add_term(energy_row, more, energy)
        program.add_term(energy_row, less, -energy)
        program.rhs[energy_row] -= energy * grams
        for k in range(len(food.nutrients)):  # pragma: no branch
            var m = network.metabolite(food.nutrients[k])
            if m not in exchange_of:
                raise Error(
                    "The network has no exchange of ", food.nutrients[k]
                )
            if m not in supply_row:
                # uptake + leftover = supply, with uptake = -flux.
                var row = program.add_row(0.0)
                var leftover = program.add_variable(
                    0.0, inf[DType.float64](), 0.0
                )
                var flux = first + exchange_of[m]
                program.lower[flux] = -OPEN_FLUX
                program.add_term(row, flux, 1.0)
                program.add_term(row, leftover, -1.0)
                supply_row[m] = row
            var row = supply_row[m]
            program.add_term(row, more, food.contents[k])
            program.add_term(row, less, -food.contents[k])
            program.rhs[row] -= food.contents[k] * grams
    var answer = solve_linear_program(program)
    var out = DietChange(answer.status, answer.objective)
    if answer.status != LP_OPTIMAL:
        return out^
    for k in range(len(foods)):  # pragma: no branch
        out.changes.append(
            Mass64(answer.values[added[k]] - answer.values[removed[k]], GRAM64)
        )
    for r in range(len(network.reactions)):  # pragma: no branch
        out.fluxes.append(answer.values[first + r])
    return out^
