# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Metabolic networks and their flux balance analysis.

- `MetabolicNetwork` holds the metabolites, the reactions and their bounds.
- `read_cobra_json` reads a network from the JSON format of COBRA models.
- `flux_balance` finds the steady fluxes with the most or the least flux of
  one reaction.
- `flux_range` finds the range of a reaction that keeps a share of the best
  flux of another: flux variability analysis.
- `exchanges` lists the reactions that trade a metabolite with the outside.

At steady state each metabolite is made as fast as it is used: S v = 0, with
S the stoichiometric matrix and v the fluxes. Flux balance analysis picks v
within its bounds by a linear program. See Orth, Thiele and Palsson, "What
is flux balance analysis?", Nature Biotechnology 28, 2010.

A flux has the unit of the bounds. A COBRA model has millimoles in an hour
for each gram of dry cells, and a whole-body model has millimoles in a day.

This is original code. The COBRA Toolbox has the GPL, so none of its source
is here. A genome-scale model of 1805 metabolites and 2583 reactions takes
some seconds. The whole-body models Harvey and Harvetta have more than 80000
reactions and are out of reach.
"""

from extensions.numerics.linear_program import (
    LP_OPTIMAL,
    LinearProgram,
    LinearSolution,
    solve_linear_program,
)
from loaders.json import JsonDocument, parse_json
from std.collections import Dict

comptime OPEN_FLUX = 1000.0
"""The bound of a flux with no limit of its own, as COBRA models use it."""


@fieldwise_init
struct FluxGoal(Equatable, ImplicitlyCopyable, Writable):
    """Whether to raise or to lower a flux."""

    var value: Int
    """0 for the most flux, 1 for the least."""

    def is_valid(self) -> Bool:
        """Return True if this names one of the two goals.

        Returns:
            Whether the value is 0 or 1.
        """
        return 0 <= self.value <= 1


comptime MAXIMIZE_FLUX = FluxGoal(0)
"""Find the most flux."""
comptime MINIMIZE_FLUX = FluxGoal(1)
"""Find the least flux."""


def goal_cost(goal: FluxGoal) raises -> Float64:
    """Return the cost of one unit of flux for a goal.

    Args:
        goal: The goal.

    Returns:
        -1 to raise the flux, and 1 to lower it.

    Raises:
        Error: If the goal is not valid.
    """
    if not goal.is_valid():
        raise Error("A flux goal must be the most or the least")
    return -1.0 if goal == MAXIMIZE_FLUX else 1.0


@fieldwise_init
struct Exchange(ImplicitlyCopyable, Movable):
    """A reaction that only takes a metabolite out of the network."""

    var reaction: Int
    """The index of the reaction. A flux below 0 is an uptake."""
    var metabolite: Int
    """The index of the metabolite."""


struct MetabolicNetwork(Copyable, Movable):
    """A network of reactions between metabolites."""

    var metabolites: List[String]
    """The name of each metabolite."""
    var reactions: List[String]
    """The name of each reaction."""
    var lower: List[Float64]
    """The least flux of each reaction."""
    var upper: List[Float64]
    """The most flux of each reaction."""
    var members: List[List[Int]]
    """The metabolites of each reaction."""
    var amounts: List[List[Float64]]
    """The amount of each of them that one unit of flux makes. Below 0 it is
    used."""
    var _places: Dict[String, Int]
    var _reaction_places: Dict[String, Int]

    def __init__(out self):
        """Create a network with no metabolite and no reaction."""
        self.metabolites = List[String]()
        self.reactions = List[String]()
        self.lower = List[Float64]()
        self.upper = List[Float64]()
        self.members = List[List[Int]]()
        self.amounts = List[List[Float64]]()
        self._places = Dict[String, Int]()
        self._reaction_places = Dict[String, Int]()

    def add_metabolite(mut self, name: String) raises -> Int:
        """Add a metabolite.

        Args:
            name: The name. It must be new.

        Returns:
            The index of the metabolite.

        Raises:
            Error: If the network has the name.
        """
        if name in self._places:
            raise Error("The network has two metabolites ", name)
        self._places[name] = len(self.metabolites)
        self.metabolites.append(name)
        return len(self.metabolites) - 1

    def add_reaction(
        mut self,
        name: String,
        var metabolites: List[Int],
        var amounts: List[Float64],
        lower: Float64,
        upper: Float64,
    ) raises -> Int:
        """Add a reaction.

        Args:
            name: The name. It must be new.
            metabolites: The index of each metabolite of the reaction.
            amounts: The amount of each that one unit of flux makes, below 0
                for one that it uses.
            lower: The least flux.
            upper: The most flux, at least the least.

        Returns:
            The index of the reaction.

        Raises:
            Error: If the network has the name, the lists differ in size, an
                index is out of range or the bounds are out of order.
        """
        if name in self._reaction_places:
            raise Error("The network has two reactions ", name)
        if len(metabolites) != len(amounts):
            raise Error("A reaction needs one amount for each metabolite")
        for m in metabolites:  # pragma: no branch
            if m < 0 or m >= len(self.metabolites):
                raise Error("A reaction names a metabolite that is not there")
        if not (lower <= upper):
            raise Error("The bounds of a flux are out of order")
        self._reaction_places[name] = len(self.reactions)
        self.reactions.append(name)
        self.members.append(metabolites^)
        self.amounts.append(amounts^)
        self.lower.append(lower)
        self.upper.append(upper)
        return len(self.reactions) - 1

    def metabolite(self, name: String) raises -> Int:
        """Return the index of a metabolite.

        Args:
            name: The name.

        Returns:
            The index.

        Raises:
            Error: If the network has no such metabolite.
        """
        if name not in self._places:
            raise Error("The network has no metabolite ", name)
        return self._places[name]

    def reaction(self, name: String) raises -> Int:
        """Return the index of a reaction.

        Args:
            name: The name.

        Returns:
            The index.

        Raises:
            Error: If the network has no such reaction.
        """
        if name not in self._reaction_places:
            raise Error("The network has no reaction ", name)
        return self._reaction_places[name]

    def require_reaction(self, reaction: Int) raises:
        """Refuse an index that is not a reaction.

        Args:
            reaction: The index.

        Raises:
            Error: If the index is out of range.
        """
        if reaction < 0 or reaction >= len(self.reactions):
            raise Error("The network has no reaction ", reaction)

    def set_bounds(
        mut self, reaction: Int, lower: Float64, upper: Float64
    ) raises:
        """Set the bounds of a reaction.

        Args:
            reaction: The index of the reaction.
            lower: The least flux.
            upper: The most flux.

        Raises:
            Error: If the index is out of range or the bounds are out of
                order.
        """
        self.require_reaction(reaction)
        if not (lower <= upper):
            raise Error("The bounds of a flux are out of order")
        self.lower[reaction] = lower
        self.upper[reaction] = upper

    def exchanges(self) -> List[Exchange]:
        """Return the exchange reactions.

        Returns:
            Each reaction with one metabolite and the amount -1.
        """
        var out = List[Exchange]()
        for r in range(len(self.reactions)):  # pragma: no branch
            if len(self.members[r]) == 1 and self.amounts[r][0] == -1:
                out.append(Exchange(r, self.members[r][0]))
        return out^

    def add_to(self, mut program: LinearProgram) raises -> Int:
        """Add the network to a linear program, with no cost.

        Each reaction becomes a variable and each metabolite a row.

        Args:
            program: The program to extend.

        Returns:
            The variable of the first reaction. The others follow it.

        Raises:
            Error: If a bound is not finite, or an amount is not.
        """
        var first = len(program.cost)
        var row = len(program.rhs)
        for _ in self.metabolites:  # pragma: no branch
            _ = program.add_row(0.0)
        for r in range(len(self.reactions)):  # pragma: no branch
            var v = program.add_variable(self.lower[r], self.upper[r], 0.0)
            for k in range(len(self.members[r])):  # pragma: no branch
                program.add_term(
                    row + self.members[r][k], v, self.amounts[r][k]
                )
        return first


def flux_balance(
    network: MetabolicNetwork, reaction: Int, goal: FluxGoal
) raises -> LinearSolution:
    """Find the steady fluxes with the most or the least flux of a reaction.

    The flux of the reaction is unique. The other fluxes can have more than
    one answer, and this returns one of them.

    Args:
        network: The network. Each least flux must be finite.
        reaction: The index of the reaction.
        goal: Whether to raise or to lower its flux.

    Returns:
        The status, the flux of the reaction as the objective, and the flux
        of each reaction as the values.

    Raises:
        Error: If the index or the goal is out of range, or a bound is not
            finite.
    """
    network.require_reaction(reaction)
    var cost = goal_cost(goal)
    var program = LinearProgram()
    var first = network.add_to(program)
    program.cost[first + reaction] = cost
    var out = solve_linear_program(program)
    out.objective *= cost
    return out^


def flux_range(
    network: MetabolicNetwork, target: Int, share: Float64, reaction: Int
) raises -> Tuple[Float64, Float64]:
    """Return the range of a flux that keeps a share of the best of another.

    Args:
        network: The network.
        target: The reaction whose flux must stay high. Its most flux must
            be 0 or more.
        share: The share of its most flux to keep, from 0 to 1.
        reaction: The reaction whose range to find.

    Returns:
        The least and the most flux of the reaction.

    Raises:
        Error: If an argument is out of range, the network has no steady
            flux, or a flux has no bound.
    """
    if not (share >= 0 and share <= 1):
        raise Error("The share of a flux must be from 0 to 1")
    var best = require_optimal(flux_balance(network, target, MAXIMIZE_FLUX))
    if best.objective < 0:
        raise Error("The most flux of the target must be 0 or more")
    var held = network.copy()
    # Leave room for the rounding of the best flux.
    var floor = share * best.objective * (1.0 - 1e-9)
    held.set_bounds(target, max(floor, held.lower[target]), held.upper[target])
    var low = require_optimal(flux_balance(held, reaction, MINIMIZE_FLUX))
    var high = require_optimal(flux_balance(held, reaction, MAXIMIZE_FLUX))
    return (low.objective, high.objective)


def require_optimal(var solution: LinearSolution) raises -> LinearSolution:
    """Return a solution that is optimal.

    Args:
        solution: The solution.

    Returns:
        The same solution.

    Raises:
        Error: If its status is not `LP_OPTIMAL`.
    """
    if solution.status != LP_OPTIMAL:
        raise Error("The fluxes have no steady state with a bounded goal")
    return solution^


def _name(document: JsonDocument, node: Int) raises -> String:
    """Return the id of a metabolite or a reaction."""
    return document.string(
        document.required(node, "id", "A COBRA model has a part with no id")
    )


def read_cobra_json(text: String) raises -> MetabolicNetwork:
    """Read a network from the JSON format of COBRA models.

    `cobra.io.save_json_model` writes this format, and the BiGG database
    serves it. The reader takes the ids, the stoichiometry and the bounds,
    and ignores the rest, such as the genes.

    Args:
        text: The JSON text.

    Returns:
        The network.

    Raises:
        Error: If the text is not JSON, a part is missing, a reaction names
            a metabolite that is not listed, or bounds are out of order.
    """
    var document = parse_json(text)
    var complaint = String("A COBRA model needs metabolites and reactions")
    var root = document.root()
    var out = MetabolicNetwork()
    var listed = document.required(root, "metabolites", complaint)
    for k in range(document.length(listed)):
        _ = out.add_metabolite(_name(document, document.at(listed, k)))
    var reactions = document.required(root, "reactions", complaint)
    var missing = String("A COBRA reaction needs metabolites and two bounds")
    for k in range(document.length(reactions)):  # pragma: no branch
        var node = document.at(reactions, k)
        var parts = document.required(node, "metabolites", missing)
        var members = List[Int]()
        var amounts = List[Float64]()
        for m in range(document.length(parts)):
            members.append(out.metabolite(document.key(parts, m)))
            amounts.append(document.number(document.at(parts, m)))
        _ = out.add_reaction(
            _name(document, node),
            members^,
            amounts^,
            document.number(document.required(node, "lower_bound", missing)),
            document.number(document.required(node, "upper_bound", missing)),
        )
    return out^
