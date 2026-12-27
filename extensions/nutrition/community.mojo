# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The growth of the microbes of a gut on a diet, by cooperative trade-off.

- `CommunityMember` holds the network of a taxon and its abundance.
- `Medium` holds the nutrients that reach the community.
- `grow_community` finds the growth rate of each taxon, and what the
  community takes up and gives off, such as butyrate.

The method is that of MICOM: Diener, Gibbons and Resendis-Antonio, "MICOM:
Metagenome-Scale Modeling To Infer Metabolic Interactions in the Gut
Microbiota", mSystems 5(1), 2020. Each taxon has its own steady fluxes. They
share the medium, so one can use what another gives off. The growth of the
community is the mean of the rates mu, weighted by the abundances a:

1. Find the largest community growth, by a linear program.
2. Keep a share of it, the trade-off, and find the rates with the least sum
   of squares. That spreads the growth over the taxa and makes it unique.

The second step is a quadratic program. Wolfe's method, "Finding the nearest
point in a polytope", Mathematical Programming 11, 1976, solves it with one
linear program in each step. The answer is exact up to rounding.

This is original code, and shares no source with MICOM. The program holds
all the networks at once, so it takes core models or a few genome-scale ones,
and not the hundred full models of a real gut. Tests of such models against
fermented samples give mixed results, so a result is a hypothesis.
"""

from extensions.numerics.dense import DenseMatrix, solve
from extensions.numerics.linear_program import (
    LinearProgram,
    solve_linear_program,
)
from extensions.numerics.vector import dot, zeros
from extensions.nutrition.metabolism import (
    MetabolicNetwork,
    OPEN_FLUX,
    require_optimal,
)
from std.collections import Dict
from std.math import isfinite

# The largest gap of the sum of squares at the end of Wolfe's method.
comptime _GAP = 1e-10
# Two corners with rates this near are one. The linear program gives each
# bound a room of 1e-9, so one corner can come back a little moved.
comptime _SAME = 1e-6


struct CommunityMember(Copyable, Movable):
    """A taxon of a community."""

    var network: MetabolicNetwork
    """The network of the taxon. Its exchange reactions trade with the
    medium. A metabolite with the same name in two networks is the same."""
    var growth: Int
    """The index of the reaction that makes biomass."""
    var abundance: Float64
    """The share of the biomass of the community. The shares are scaled to
    the sum 1."""

    def __init__(
        out self,
        var network: MetabolicNetwork,
        growth: Int,
        abundance: Float64,
    ) raises:
        """Create a member.

        Args:
            network: The network of the taxon.
            growth: The index of the biomass reaction. Its least flux must
                be 0 or more.
            abundance: The abundance, positive and finite.

        Raises:
            Error: If the index or the abundance is out of range, or the
                growth can be below 0.
        """
        network.require_reaction(growth)
        if network.lower[growth] < 0:
            raise Error("The growth of a taxon cannot be below 0")
        if not (abundance > 0) or not isfinite(abundance):
            raise Error("An abundance must be positive and finite")
        self.network = network^
        self.growth = growth
        self.abundance = abundance


struct Medium(Copyable, Movable):
    """The nutrients that reach a community."""

    var names: List[String]
    """The name of each metabolite."""
    var supplies: List[Float64]
    """The most of each that the community can take up."""

    def __init__(out self):
        """Create a medium with no nutrient."""
        self.names = List[String]()
        self.supplies = List[Float64]()

    def add(mut self, metabolite: String, supply: Float64) raises:
        """Add a nutrient.

        Args:
            metabolite: The name. It must be new.
            supply: The most uptake, 0 or more and finite, for one gram of
                community.

        Raises:
            Error: If the medium has the name or the supply is out of range.
        """
        if metabolite in self.names:
            raise Error("The medium has two nutrients ", metabolite)
        if not (supply >= 0) or not isfinite(supply):
            raise Error("A supply must be 0 or more and finite")
        self.names.append(metabolite)
        self.supplies.append(supply)


struct CommunityGrowth(Copyable, Movable):
    """The growth and the trade of a community."""

    var best: Float64
    """The largest community growth."""
    var community: Float64
    """The community growth at the trade-off."""
    var rates: List[Float64]
    """The growth rate of each member."""
    var metabolites: List[String]
    """The name of each metabolite of the medium."""
    var trades: List[Float64]
    """What the community gives off of each. Below 0 it is taken up."""

    def __init__(out self, best: Float64, community: Float64):
        """Create a result with no member.

        Args:
            best: The largest community growth.
            community: The community growth at the trade-off.
        """
        self.best = best
        self.community = community
        self.rates = List[Float64]()
        self.metabolites = List[String]()
        self.trades = List[Float64]()

    def trade(self, metabolite: String) raises -> Float64:
        """Return what the community gives off of a metabolite.

        Args:
            metabolite: The name.

        Returns:
            The flux, below 0 for an uptake.

        Raises:
            Error: If no member trades the metabolite.
        """
        for k in range(len(self.metabolites)):  # pragma: no branch
            if self.metabolites[k] == metabolite:
                return self.trades[k]
        raise Error("The community does not trade ", metabolite)


def _combine(
    points: List[List[Float64]], weights: List[Float64]
) raises -> List[Float64]:
    """Return a weighted sum of points."""
    var out = zeros(len(points[0]))
    for p in range(len(points)):  # pragma: no branch
        for k in range(len(out)):  # pragma: no branch
            out[k] += weights[p] * points[p][k]
    return out^


def _affine_weights(rates: List[List[Float64]]) raises -> List[Float64]:
    """Return the weights, with the sum 1, of the point nearest the origin
    in the plane through some points."""
    var n = len(rates)
    var gram = DenseMatrix(n, n)
    for i in range(n):  # pragma: no branch
        for j in range(n):  # pragma: no branch
            gram.set(i, j, 1.0 + dot(rates[i], rates[j]))
    var weights = solve(gram, List[Float64](length=n, fill=1.0))
    var total = 0.0
    for w in weights:  # pragma: no branch
        total += w
    for i in range(n):  # pragma: no branch
        weights[i] /= total
    return weights^


def _known(rates: List[List[Float64]], rate: List[Float64]) -> Bool:
    """Return True if a corner is one of the present ones."""
    for old in rates:  # pragma: no branch
        var most = 0.0
        for k in range(len(rate)):  # pragma: no branch
            most = max(most, abs(old[k] - rate[k]))
        if most <= _SAME:
            return True
    return False


def _least_squares(
    mut program: LinearProgram, growth: List[Int]
) raises -> List[Float64]:
    """Return the variables of a program with the least sum of squares of
    the growth rates, by Wolfe's method."""

    var corners = List[List[Float64]]()
    var rates = List[List[Float64]]()
    var weights = List[Float64]()
    var direction = List[Float64](length=len(growth), fill=1.0)
    while True:
        for k in range(len(growth)):  # pragma: no branch
            program.cost[growth[k]] = direction[k]
        var corner = require_optimal(
            solve_linear_program(program)
        ).values.copy()
        var rate = [corner[v] for v in growth]
        if len(corners) > 0:
            var size = dot(direction, direction)
            var gap = size - dot(direction, rate)
            if gap <= _GAP * max(1.0, size) or _known(rates, rate):
                return _combine(corners, weights)
        weights.append(0.0 if len(corners) > 0 else 1.0)
        corners.append(corner^)
        rates.append(rate^)
        while True:
            var next = _affine_weights(rates)
            # Move toward the plane's nearest point until a weight is 0.
            var step = 1.0
            var out = -1
            for k in range(len(next)):  # pragma: no branch
                if next[k] > 0:
                    continue
                var room = weights[k] / (weights[k] - next[k])
                if room < step:
                    step = room
                    out = k
            for k in range(len(next)):  # pragma: no branch
                weights[k] += step * (next[k] - weights[k])
            if out < 0:
                break
            _ = corners.pop(out)
            _ = rates.pop(out)
            _ = weights.pop(out)
        direction = _combine(rates, weights)


def grow_community(
    members: List[CommunityMember], medium: Medium, tradeoff: Float64
) raises -> CommunityGrowth:
    """Find the growth of a community on a medium.

    Each member can take up any metabolite that it has an exchange for, up
    to `OPEN_FLUX`, when the medium or another member gives it. The bounds of
    the exchange reactions of the networks do not limit the uptake.

    Args:
        members: The taxa, one or more.
        medium: The nutrients. A metabolite that is not in the medium comes
            only from a member. Each nutrient must have a member that trades
            it.
        tradeoff: The share of the largest community growth to keep, from 0
            to 1.

    Returns:
        The growth rates and the trade with the medium. The rates are unique
        and the trades can have more than one answer.

    Raises:
        Error: If there is no member, a nutrient has no trade, the trade-off
            is out of range, or the community has no steady state.
    """
    if len(members) == 0:
        raise Error("A community needs a member")
    if not (tradeoff >= 0 and tradeoff <= 1):
        raise Error("The trade-off must be from 0 to 1")
    var sum = 0.0
    for member in members:  # pragma: no branch
        sum += member.abundance
    var program = LinearProgram()
    var growth = List[Int]()
    var names = List[String]()
    var trades = List[Int]()
    var rows = List[Int]()
    var places = Dict[String, Int]()
    var mean_row = program.add_row(0.0)
    var mean = program.add_variable(0.0, OPEN_FLUX, -1.0)
    program.add_term(mean_row, mean, -1.0)
    for member in members:  # pragma: no branch
        var share = member.abundance / sum
        var first = member.network.add_to(program)
        growth.append(first + member.growth)
        program.add_term(mean_row, first + member.growth, share)
        for exchange in member.network.exchanges():  # pragma: no branch
            var name = member.network.metabolites[exchange.metabolite]
            if name not in places:
                places[name] = len(names)
                names.append(name)
                rows.append(program.add_row(0.0))
                trades.append(program.add_variable(0.0, OPEN_FLUX, 0.0))
                program.add_term(rows[places[name]], trades[places[name]], -1.0)
            program.lower[first + exchange.reaction] = -OPEN_FLUX
            program.add_term(
                rows[places[name]], first + exchange.reaction, share
            )
    for k in range(len(medium.names)):  # pragma: no branch
        if medium.names[k] not in places:
            raise Error("No member trades ", medium.names[k])
        program.lower[trades[places[medium.names[k]]]] = -medium.supplies[k]
    var best = -require_optimal(solve_linear_program(program)).objective
    program.cost[mean] = 0.0
    # Leave room for the rounding of the largest growth.
    program.lower[mean] = max(0.0, tradeoff * best * (1.0 - 1e-9))
    var fluxes = _least_squares(program, growth)
    var out = CommunityGrowth(best, fluxes[mean])
    for v in growth:  # pragma: no branch
        out.rates.append(fluxes[v])
    for v in trades:  # pragma: no branch
        out.trades.append(fluxes[v])
    out.metabolites = names^
    return out^
