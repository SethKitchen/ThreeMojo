# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Linear programs with bounded variables, by the primal simplex method.

A program has variables with bounds, and rows that each fix a sum:

    minimize c . x   with   A x = b,   lower <= x <= upper.

- `LinearProgram` holds the program. `add_row` adds a row, `add_variable`
  adds a variable, and `add_term` adds an entry of A.
- `solve_linear_program` solves it. The result has a `LinearStatus`.

An inequality is a row with a slack variable: a variable from 0 to infinity
with one entry. Each lower bound must be finite. An upper bound can be
infinite.

The method is the revised simplex method. A nonbasic variable rests at
either bound. The basis is a product of sparse elementary matrices, which
the solver builds again from the program after each 100 steps, so errors do
not add up. The entering variable has the largest reduced cost. After a run
of steps that gain nothing, random weights on the reduced costs keep the
method from a cycle. The ratio test of Harris gives each bound a room of
1e-9 and takes the largest pivot within it.

The answer meets each bound to about 1e-9, so scale a program to fluxes or
amounts near 1 to 1000. A genome-scale metabolic model of 1805 rows and 2583
variables takes some seconds.

Reference: Chvatal, "Linear Programming", Freeman, 1983, chapters 7 and
8; Harris, "Pivot selection methods of the Devex LP code", Mathematical
Programming 5, 1973.
"""

from extensions.numerics.noise import Xorshift64
from extensions.numerics.vector import zeros
from std.math import inf, isfinite

# The most steps in a row with no gain before the random rule starts.
comptime _STALL = 50
# The most steps before a new factorization.
comptime _FRESH = 100
# The most steps of a solve.
comptime _MOST_STEPS = 10000000
# A reduced cost below this counts as 0.
comptime _TOLERANCE = 1e-9
# The room that the ratio test gives each bound.
comptime _ROOM = 1e-9
# A pivot below this is too small to use.
comptime _LEAST_PIVOT = 1e-9
# An entry of a solved column below this is the rounding of 0.
comptime _ROUNDING = 1e-14


struct LinearStatus(Equatable, ImplicitlyCopyable, Writable):
    """How the solution of a linear program ended."""

    var value: Int
    """0 for optimal, 1 for infeasible and 2 for unbounded."""

    def __init__(out self, value: Int):
        """Create a status.

        Args:
            value: The number of the status.
        """
        self.value = value

    def is_valid(self) -> Bool:
        """Return True if this names one of the three endings.

        Returns:
            Whether the value is from 0 to 2.
        """
        return 0 <= self.value <= 2


comptime LP_OPTIMAL = LinearStatus(0)
comptime LP_INFEASIBLE = LinearStatus(1)
comptime LP_UNBOUNDED = LinearStatus(2)


struct LinearSolution(Copyable, Movable):
    """The answer of a linear program."""

    var status: LinearStatus
    """How the solution ended. The other fields hold only when it is
    `LP_OPTIMAL`."""
    var objective: Float64
    """The least cost."""
    var values: List[Float64]
    """The value of each variable."""

    def __init__(
        out self,
        status: LinearStatus,
        objective: Float64,
        var values: List[Float64],
    ):
        """Create an answer.

        Args:
            status: How the solution ended.
            objective: The least cost.
            values: The value of each variable.
        """
        self.status = status
        self.objective = objective
        self.values = values^


struct LinearProgram(Copyable, Movable):
    """A linear program with bounded variables and equality rows."""

    var rhs: List[Float64]
    """The sum b that each row fixes."""
    var lower: List[Float64]
    """The lower bound of each variable."""
    var upper: List[Float64]
    """The upper bound of each variable."""
    var cost: List[Float64]
    """The cost c of each variable."""
    var term_rows: List[Int]
    """The row of each entry of A."""
    var term_variables: List[Int]
    """The variable of each entry of A."""
    var term_values: List[Float64]
    """The value of each entry of A. Entries of one place add up."""

    def __init__(out self):
        """Create a program with no row and no variable."""
        self.rhs = List[Float64]()
        self.lower = List[Float64]()
        self.upper = List[Float64]()
        self.cost = List[Float64]()
        self.term_rows = List[Int]()
        self.term_variables = List[Int]()
        self.term_values = List[Float64]()

    def add_row(mut self, rhs: Float64) raises -> Int:
        """Add a row.

        Args:
            rhs: The sum that the row fixes. Finite.

        Returns:
            The index of the row.

        Raises:
            Error: If the sum is not finite.
        """
        if not isfinite(rhs):
            raise Error("A linear program needs finite row sums")
        self.rhs.append(rhs)
        return len(self.rhs) - 1

    def add_variable(
        mut self, lower: Float64, upper: Float64, cost: Float64
    ) raises -> Int:
        """Add a variable.

        Args:
            lower: The lower bound. Finite.
            upper: The upper bound, at least the lower. It can be infinite.
            cost: The cost of one unit. Finite.

        Returns:
            The index of the variable.

        Raises:
            Error: If a bound or the cost is out of range.
        """
        if not isfinite(lower) or not isfinite(cost):
            raise Error("A variable needs a finite lower bound and cost")
        if not (upper >= lower):
            raise Error("An upper bound must be at least the lower bound")
        self.lower.append(lower)
        self.upper.append(upper)
        self.cost.append(cost)
        return len(self.cost) - 1

    def add_term(mut self, row: Int, variable: Int, value: Float64) raises:
        """Add an entry of a row.

        Args:
            row: The index of the row.
            variable: The index of the variable.
            value: The amount to add to the coefficient. Finite.

        Raises:
            Error: If an index is out of range or the value is not finite.
        """
        if row < 0 or row >= len(self.rhs):
            raise Error("A linear program has no such row")
        if variable < 0 or variable >= len(self.cost):
            raise Error("A linear program has no such variable")
        if not isfinite(value):
            raise Error("A linear program needs finite coefficients")
        self.term_rows.append(row)
        self.term_variables.append(variable)
        self.term_values.append(value)


struct _Columns(Movable):
    """The sparse columns of a program, with one unit column for each row
    after them."""

    var rows: Int
    var count: Int
    var starts: List[Int]
    var places: List[Int]
    var values: List[Float64]

    def __init__(out self, program: LinearProgram):
        """Sort the terms of a program by column."""
        var n = len(program.cost)
        var m = len(program.rhs)
        var starts = List[Int](length=n + m + 1, fill=0)
        for v in program.term_variables:
            starts[v + 1] += 1
        for i in range(m):
            starts[n + i + 1] = 1
        for j in range(n + m):  # pragma: no branch
            starts[j + 1] += starts[j]
        var next = starts.copy()
        var places = List[Int](length=starts[n + m], fill=0)
        var values = List[Float64](length=starts[n + m], fill=1.0)
        for t in range(len(program.term_values)):
            var at = next[program.term_variables[t]]
            next[program.term_variables[t]] += 1
            places[at] = program.term_rows[t]
            values[at] = program.term_values[t]
        for i in range(m):
            places[starts[n + i]] = i
        self.rows = m
        self.count = n + m
        self.starts = starts^
        self.places = places^
        self.values = values^

    def spread(self, column: Int, scale: Float64, mut into: List[Float64]):
        """Add a multiple of a column to a dense vector."""
        for k in range(self.starts[column], self.starts[column + 1]):
            into[self.places[k]] += scale * self.values[k]

    def product(self, column: Int, vector: List[Float64]) -> Float64:
        """Return the dot product of a column with a dense vector."""
        var out = 0.0
        for k in range(self.starts[column], self.starts[column + 1]):
            out += self.values[k] * vector[self.places[k]]
        return out


struct _Basis(Movable):
    """The inverse of the basic columns, as a product of matrices that each
    differ from the identity in one column."""

    var members: List[Int]
    """The basic column of each row."""
    var pivot_rows: List[Int]
    var pivots: List[Float64]
    var starts: List[Int]
    var places: List[Int]
    var values: List[Float64]

    def __init__(out self, var members: List[Int]):
        """Hold the basic columns, with no factor yet."""
        self.members = members^
        self.pivot_rows = List[Int]()
        self.pivots = List[Float64]()
        self.starts = [0]
        self.places = List[Int]()
        self.values = List[Float64]()

    def append(mut self, row: Int, solved: List[Float64]):
        """Add the factor of a solved column that takes over a row."""
        for i in range(len(solved)):  # pragma: no branch
            if i != row and abs(solved[i]) > _ROUNDING:
                self.places.append(i)
                self.values.append(solved[i])
        self.pivot_rows.append(row)
        self.pivots.append(solved[row])
        self.starts.append(len(self.places))

    def solve(self, mut vector: List[Float64]):
        """Multiply a vector by the inverse of the basis."""
        for e in range(len(self.pivots)):
            var row = self.pivot_rows[e]
            if vector[row] == 0:
                continue
            var share = vector[row] / self.pivots[e]
            vector[row] = share
            for k in range(self.starts[e], self.starts[e + 1]):
                vector[self.places[k]] -= share * self.values[k]

    def solve_transposed(self, mut vector: List[Float64]):
        """Multiply a vector by the transposed inverse of the basis."""
        for e in range(len(self.pivots) - 1, -1, -1):
            var row = self.pivot_rows[e]
            var rest = vector[row]
            for k in range(self.starts[e], self.starts[e + 1]):
                rest -= self.values[k] * vector[self.places[k]]
            vector[row] = rest / self.pivots[e]

    def _order(self, columns: _Columns) -> List[Int]:
        """Return the basic columns in an order that makes few new entries:
        first each that has a row to itself, then the short ones."""
        var m = columns.rows
        # The columns of each row.
        var count = List[Int](length=m, fill=0)
        var holders = List[List[Int]](length=m, fill=List[Int]())
        for c in range(m):
            var j = self.members[c]
            for k in range(
                columns.starts[j], columns.starts[j + 1]
            ):  # pragma: no branch
                count[columns.places[k]] += 1
                holders[columns.places[k]].append(c)
        var out = List[Int]()
        var used = List[Bool](length=m, fill=False)
        var queue = [i for i in range(m) if count[i] == 1]
        while len(queue) > 0:
            var row = queue.pop()
            for c in holders[row]:  # pragma: no branch
                if used[c]:
                    continue
                used[c] = True
                var j = self.members[c]
                out.append(j)
                for k in range(
                    columns.starts[j], columns.starts[j + 1]
                ):  # pragma: no branch
                    count[columns.places[k]] -= 1
                    if count[columns.places[k]] == 1:
                        queue.append(columns.places[k])
        var sizes = List[List[Int]]()
        for c in range(m):
            if used[c]:
                continue
            var j = self.members[c]
            var size = columns.starts[j + 1] - columns.starts[j]
            while len(sizes) <= size:
                sizes.append(List[Int]())
            sizes[size].append(j)
        for group in sizes:
            for j in group:
                out.append(j)
        return out^

    def factor(mut self, columns: _Columns) raises:
        """Build the factors again from the columns."""
        var m = columns.rows
        var order = self._order(columns)
        self.pivot_rows.clear()
        self.pivots.clear()
        self.starts = [0]
        self.places.clear()
        self.values.clear()
        var taken = List[Bool](length=m, fill=False)
        for j in order:
            var solved = zeros(m)
            columns.spread(j, 1.0, solved)
            self.solve(solved)
            var row = -1
            var most = _LEAST_PIVOT * 0.01
            for i in range(m):  # pragma: no branch
                if not taken[i] and abs(solved[i]) > most:
                    row = i
                    most = abs(solved[i])
            if row < 0:
                raise Error("A linear program lost its basis to rounding")
            taken[row] = True
            self.members[row] = j
            self.append(row, solved)


struct _Simplex(Movable):
    """The state of the revised simplex method."""

    var columns: _Columns
    var lower: List[Float64]
    var upper: List[Float64]
    var values: List[Float64]
    var basic: List[Bool]
    var basis: _Basis
    var noise: Xorshift64
    var age: Int
    """The steps since the last factorization."""
    var stalled: Int
    """The steps since the last gain."""

    def __init__(out self, program: LinearProgram) raises:
        """Start from the unit columns, with each variable at its lower
        bound. A unit column must have the value 0 at the end."""
        var n = len(program.cost)
        var m = len(program.rhs)
        var lower = program.lower.copy()
        var upper = program.upper.copy()
        var basic = List[Bool](length=n, fill=False)
        for _ in range(m):
            lower.append(0.0)
            upper.append(0.0)
            basic.append(True)
        self.columns = _Columns(program)
        self.values = lower.copy()
        self.lower = lower^
        self.upper = upper^
        self.basic = basic^
        self.basis = _Basis([n + i for i in range(m)])
        self.noise = Xorshift64(0x9E3779B97F4A7C15)
        self.age = 0
        self.stalled = 0

    def refresh(mut self, rhs: List[Float64]) raises:
        """Factor the basis, and find the basic values from the program."""
        self.basis.factor(self.columns)
        var rest = rhs.copy()
        for j in range(self.columns.count):  # pragma: no branch
            if not self.basic[j] and self.values[j] != 0:
                self.columns.spread(j, -self.values[j], rest)
        self.basis.solve(rest)
        for i in range(len(rest)):
            self.values[self.basis.members[i]] = rest[i]
        self.age = 0

    def excess(self, column: Int) -> Float64:
        """Return -1 for a value below its bounds, 1 for one above them, and
        0 for one within them."""
        if self.values[column] < self.lower[column] - 2.0 * _ROOM:
            return -1.0
        if self.values[column] > self.upper[column] + 2.0 * _ROOM:
            return 1.0
        return 0.0

    def entering(
        mut self, cost: List[Float64], price: List[Float64], first: Bool
    ) -> Tuple[Int, Float64]:
        """Return the column to enter and its direction. The column is -1
        at the optimum. The first phase has no cost for the nonbasic ones."""
        var best = -1
        var most = 0.0
        var way = 1.0
        for j in range(len(cost)):  # pragma: no branch
            if self.basic[j] or self.lower[j] == self.upper[j]:
                continue
            var slope = -self.columns.product(j, price)
            if not first:
                slope += cost[j]
            var high = self.values[j] > self.lower[j]
            var gain = slope if high else -slope
            if gain <= _TOLERANCE:
                continue
            if self.stalled > _STALL:
                gain *= self.noise.uniform()
            if gain > most:
                best = j
                most = gain
                way = -1.0 if high else 1.0
        return (best, way)

    def room(self, row: Int, slope: Float64) -> Float64:
        """Return the distance of the basic variable of a row to the bound
        that stops it. A slope above 0 lowers it."""
        var j = self.basis.members[row]
        var side = self.excess(j)
        # A value outside its bounds stops at the one it broke, and does not
        # stop as it goes farther out.
        if slope > 0:
            if side < 0:
                return inf[DType.float64]()
            return self.values[j] - (
                self.upper[j] if side > 0 else self.lower[j]
            )
        if side > 0:
            return inf[DType.float64]()
        return (self.lower[j] if side < 0 else self.upper[j]) - self.values[j]

    def leaving(
        self, solved: List[Float64], way: Float64, span: Float64
    ) -> Tuple[Int, Float64]:
        """Return the row that blocks a solved column first, and the step.
        The row is -1 when the column reaches its other bound first."""
        var reach = inf[DType.float64]()
        for i in range(len(solved)):
            if abs(solved[i]) > _LEAST_PIVOT:
                var room = self.room(i, way * solved[i])
                reach = min(reach, (room + _ROOM) / abs(solved[i]))
        if span <= reach:
            return (-1, span)
        var row = -1
        var step = 0.0
        var pivot = 0.0
        for i in range(len(solved)):  # pragma: no branch
            if abs(solved[i]) <= max(pivot, _LEAST_PIVOT):
                continue
            var block = self.room(i, way * solved[i]) / abs(solved[i])
            if block <= reach:
                row = i
                step = max(0.0, block)
                pivot = abs(solved[i])
        return (row, step)

    def move(
        mut self,
        column: Int,
        solved: List[Float64],
        row: Int,
        step: Float64,
        way: Float64,
    ):
        """Move a column by a step, and change the basis."""
        for i in range(len(solved)):
            self.values[self.basis.members[i]] -= way * step * solved[i]
        self.stalled = 0 if step > 1e-7 else self.stalled + 1
        if row < 0:
            self.values[column] = (
                self.upper[column] if way > 0 else self.lower[column]
            )
            return
        self.values[column] += way * step
        var old = self.basis.members[row]
        # The old variable rests at the bound that it reached.
        var middle = 0.5 * self.lower[old] + 0.5 * self.upper[old]
        self.values[old] = (
            self.lower[old] if self.values[old] <= middle else self.upper[old]
        )
        self.basic[old] = False
        self.basic[column] = True
        self.basis.members[row] = column
        self.basis.append(row, solved)
        self.age += 1

    def run(
        mut self, program: LinearProgram, limit: Int
    ) raises -> LinearStatus:
        """Step to the end, and return how it ended."""
        var m = self.columns.rows
        self.refresh(program.rhs)
        for _ in range(limit):  # pragma: no branch
            if self.age >= _FRESH:
                self.refresh(program.rhs)
            # The first phase lowers the sum of the values out of bounds.
            var price = zeros(m)
            var first = False
            for i in range(m):
                price[i] = self.excess(self.basis.members[i])
                first = first or price[i] != 0
            if not first:
                for i in range(m):
                    var j = self.basis.members[i]
                    if j < len(program.cost):
                        price[i] = program.cost[j]
            self.basis.solve_transposed(price)
            var choice = self.entering(program.cost, price, first)
            var column = choice[0]
            if column < 0:
                if self.age == 0:
                    return LP_INFEASIBLE if first else LP_OPTIMAL
                self.refresh(program.rhs)
                continue
            var solved = zeros(m)
            self.columns.spread(column, 1.0, solved)
            self.basis.solve(solved)
            var block = self.leaving(
                solved, choice[1], self.upper[column] - self.lower[column]
            )
            if not isfinite(block[1]):
                return LP_UNBOUNDED
            self.move(column, solved, block[0], block[1], choice[1])
        raise Error("A linear program did not end within its steps")


def solve_linear_program(program: LinearProgram) raises -> LinearSolution:
    """Solve a linear program.

    Args:
        program: The program, with one variable or more.

    Returns:
        The status, and at the optimum the least cost and the variables.

    Raises:
        Error: If the program has no variable, or rounding spoils the search.
    """
    return _solve(program, _MOST_STEPS)


def _solve(program: LinearProgram, limit: Int) raises -> LinearSolution:
    """Solve a linear program within a number of steps."""
    var n = len(program.cost)
    if n == 0:
        raise Error("A linear program needs a variable")
    var simplex = _Simplex(program)
    var status = simplex.run(program, limit)
    if status != LP_OPTIMAL:
        return LinearSolution(status, 0.0, List[Float64]())
    var values = zeros(n)
    var objective = 0.0
    for j in range(n):  # pragma: no branch
        values[j] = min(
            max(simplex.values[j], program.lower[j]), program.upper[j]
        )
        objective += program.cost[j] * values[j]
    return LinearSolution(LP_OPTIMAL, objective, values^)
