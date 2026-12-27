# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Linear programs with bounded variables, against hand solutions."""

from extensions.numerics.linear_program import (
    LP_INFEASIBLE,
    LP_OPTIMAL,
    LP_UNBOUNDED,
    LinearProgram,
    LinearStatus,
    _Basis,
    _Columns,
    _Simplex,
    _solve,
    solve_linear_program,
)
from std.math import inf, nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)

comptime INF = inf[DType.float64]()


def _program(
    costs: List[Float64],
    lower: List[Float64],
    upper: List[Float64],
    rows: List[List[Float64]],
    rhs: List[Float64],
) raises -> LinearProgram:
    var out = LinearProgram()
    for j in range(len(costs)):
        _ = out.add_variable(lower[j], upper[j], costs[j])
    for i in range(len(rhs)):
        var row = out.add_row(rhs[i])
        for j in range(len(costs)):
            out.add_term(row, j, rows[i][j])
    return out^


def test_dantzig_example() raises:
    # Chvatal, chapter 2: maximize 5x + 4y + 3z. The answer is 13 at
    # (2, 0, 1).
    var program = _program(
        [-5, -4, -3, 0, 0, 0],
        [0, 0, 0, 0, 0, 0],
        [INF, INF, INF, INF, INF, INF],
        [
            [2, 3, 1, 1, 0, 0],
            [4, 1, 2, 0, 1, 0],
            [3, 4, 2, 0, 0, 1],
        ],
        [5, 11, 8],
    )
    var answer = solve_linear_program(program)
    assert_true(answer.status == LP_OPTIMAL)
    assert_almost_equal(answer.objective, -13, atol=1e-12)
    assert_almost_equal(answer.values[0], 2, atol=1e-12)
    assert_almost_equal(answer.values[1], 0, atol=1e-12)
    assert_almost_equal(answer.values[2], 1, atol=1e-12)


def test_bounds() raises:
    # x + y = 3 with x in [-1, 2] and y in [-4, 2.5]: the least x - y is at
    # y = 2.5, and the most at x = 2.
    var low = _program([1, -1], [-1, -4], [2, 2.5], [[1, 1]], [3])
    var answer = solve_linear_program(low)
    assert_almost_equal(answer.objective, -2, atol=1e-12)
    assert_almost_equal(answer.values[0], 0.5, atol=1e-12)
    assert_almost_equal(answer.values[1], 2.5, atol=1e-12)
    var high = _program([-1, 1], [-1, -4], [2, 2.5], [[1, 1]], [3])
    answer = solve_linear_program(high)
    assert_almost_equal(answer.values[0], 2, atol=1e-12)
    assert_almost_equal(answer.values[1], 1, atol=1e-12)
    # A variable that no row holds goes from bound to bound. A fixed one
    # stays.
    var free = _program([-1, 2, -3], [-1, -4, 7], [2, 2.5, 7], [], [])
    answer = solve_linear_program(free)
    assert_equal(answer.values[0], 2)
    assert_equal(answer.values[1], -4)
    assert_equal(answer.values[2], 7)
    assert_equal(answer.objective, -31)
    # A negative row sum.
    var negative = _program([1, 1], [-9, -9], [9, 9], [[1, 2]], [-20])
    answer = solve_linear_program(negative)
    assert_almost_equal(answer.objective, -14.5, atol=1e-12)


def test_leaves_the_upper_bound() raises:
    # The first phase leaves x at its upper bound, and the cost takes it
    # back.
    var program = _program(
        [1, 0, 0], [0, 0, 0], [1, 5, 5], [[4, 1, 0], [0, 1, 1]], [5, 6]
    )
    var answer = solve_linear_program(program)
    assert_almost_equal(answer.values[0], 0, atol=1e-12)
    assert_almost_equal(answer.values[1], 5, atol=1e-12)
    assert_almost_equal(answer.values[2], 1, atol=1e-12)


def test_endings() raises:
    var none = _program([1, 1], [0, 0], [1, 1], [[1, 1]], [3])
    assert_true(solve_linear_program(none).status == LP_INFEASIBLE)
    var far = _program([-1, 0], [0, 0], [INF, INF], [[1, -1]], [0])
    assert_true(solve_linear_program(far).status == LP_UNBOUNDED)
    # The same row twice is no contradiction.
    var twice = _program([1, 1], [0, 0], [9, 9], [[1, 2], [1, 2]], [4, 4])
    var answer = solve_linear_program(twice)
    assert_true(answer.status == LP_OPTIMAL)
    assert_almost_equal(answer.objective, 2, atol=1e-12)
    # A row and its double with another sum is one.
    var odd = _program([1, 1], [0, 0], [9, 9], [[1, 2], [2, 4]], [4, 9])
    assert_true(solve_linear_program(odd).status == LP_INFEASIBLE)
    assert_false(LinearStatus(3).is_valid())
    assert_false(LinearStatus(-1).is_valid())
    assert_true(LP_UNBOUNDED.is_valid())


def test_degenerate_programs() raises:
    # Beale's example cycles by the largest reduced cost with some pivot
    # rules. The least cost is -1/20.
    var beale = _program(
        [-0.75, 150, -0.02, 6, 0, 0, 0],
        [0, 0, 0, 0, 0, 0, 0],
        [INF, INF, INF, INF, INF, INF, INF],
        [
            [0.25, -60, -0.04, 9, 1, 0, 0],
            [0.5, -90, -0.02, 3, 0, 1, 0],
            [0, 0, 1, 0, 0, 0, 1],
        ],
        [0, 0, 1],
    )
    assert_almost_equal(
        solve_linear_program(beale).objective, -0.05, atol=1e-12
    )
    # An assignment of 12 to 12 is very degenerate: 144 variables, and a
    # step that gains nothing is common. The cost (i - j)^2 has the least
    # sum 0. A cost that depends on i + j alone keeps many answers.
    var program = LinearProgram()
    var n = 12
    for _ in range(2 * n):
        _ = program.add_row(1)
    for i in range(n):
        for j in range(n):
            var v = program.add_variable(
                0, INF, Float64((i * 7 + j * 5) % 11) - 3.0
            )
            program.add_term(i, v, 1)
            program.add_term(n + j, v, 1)
    var answer = solve_linear_program(program)
    assert_true(answer.status == LP_OPTIMAL)
    for v in answer.values:
        assert_true(v < 1e-9 or v > 1 - 1e-9)


def test_transport_program() raises:
    # 40 plants supply 40 towns, each 1 unit more than the one before. The
    # cost is the distance |i - j|, so each plant supplies its own town. The
    # program has more steps than one factorization holds.
    var program = LinearProgram()
    var n = 40
    for _ in range(2):
        for i in range(n):
            _ = program.add_row(Float64(i + 1))
    for i in range(n):
        for j in range(n):
            var v = program.add_variable(0, INF, Float64(abs(i - j)) + 1.0)
            program.add_term(i, v, 1)
            program.add_term(n + j, v, 1)
    var answer = solve_linear_program(program)
    assert_true(answer.status == LP_OPTIMAL)
    assert_almost_equal(answer.objective, 820, atol=1e-6)
    for i in range(n):
        assert_almost_equal(answer.values[i * n + i], Float64(i + 1), atol=1e-6)


def test_hidden_assignment() raises:
    # Each of 30 rows takes one of 30 columns. The cost u_i + v_j + r_ij has
    # r = 0 on a hidden assignment and more elsewhere, so that assignment is
    # the best and costs the sum of u and v. Almost every step gains nothing.
    var program = LinearProgram()
    var n = 30
    for _ in range(2 * n):
        _ = program.add_row(1)
    var best = 0.0
    for i in range(n):
        best += Float64(i % 5) + Float64(i % 7)
        for j in range(n):
            var extra = Float64((i * 11 + j * 17) % 13 + 1)
            if j == (i * 7 + 3) % n:
                extra = 0
            var v = program.add_variable(
                0, INF, Float64(i % 5) + Float64(j % 7) + extra
            )
            program.add_term(i, v, 1)
            program.add_term(n + j, v, 1)
    var answer = solve_linear_program(program)
    assert_true(answer.status == LP_OPTIMAL)
    assert_almost_equal(answer.objective, best, atol=1e-6)
    for i in range(n):
        assert_almost_equal(
            answer.values[i * n + (i * 7 + 3) % n], 1, atol=1e-6
        )


def test_solver_limits() raises:
    var program = _program([1, 1], [0, 0], [9, 9], [[1, 2]], [4])
    with assert_raises(contains="did not end"):
        _ = _solve(program, 1)
    # Two equal columns are no basis.
    var twins = _program([0, 0], [0, 0], [1, 1], [[1, 1], [2, 2]], [1, 2])
    var basis = _Basis([0, 1])
    with assert_raises(contains="lost its basis"):
        basis.factor(_Columns(twins))


def test_random_rule_after_a_stall() raises:
    # After a run of steps with no gain, each improving column can enter, and
    # a column that does not improve cannot.
    var program = _program([-3, -2, 1], [0, 0, 0], [9, 9, 9], [[1, 1, 1]], [4])
    var simplex = _Simplex(program)
    var price: List[Float64] = [0]
    assert_equal(simplex.entering(program.cost, price, False)[0], 0)
    simplex.stalled = 99
    var seen = List[Int](length=3, fill=0)
    for _ in range(60):
        seen[simplex.entering(program.cost, price, False)[0]] += 1
    assert_true(seen[0] > 0 and seen[1] > 0)
    assert_equal(seen[2], 0)


def test_refusals() raises:
    var program = LinearProgram()
    with assert_raises(contains="needs a variable"):
        _ = solve_linear_program(program)
    with assert_raises(contains="finite row sums"):
        _ = program.add_row(INF)
    with assert_raises(contains="finite lower bound"):
        _ = program.add_variable(-INF, 1, 0)
    with assert_raises(contains="finite lower bound"):
        _ = program.add_variable(0, 1, INF)
    with assert_raises(contains="at least the lower"):
        _ = program.add_variable(0, -1, 0)
    with assert_raises(contains="at least the lower"):
        _ = program.add_variable(0, nan[DType.float64](), 0)
    _ = program.add_row(1)
    _ = program.add_variable(0, 1, 0)
    with assert_raises(contains="no such row"):
        program.add_term(1, 0, 1)
    with assert_raises(contains="no such row"):
        program.add_term(-1, 0, 1)
    with assert_raises(contains="no such variable"):
        program.add_term(0, 1, 1)
    with assert_raises(contains="no such variable"):
        program.add_term(0, -1, 1)
    with assert_raises(contains="finite coefficients"):
        program.add_term(0, 0, INF)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
