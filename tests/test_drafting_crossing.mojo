# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Where entities meet, and the trims and extensions of a line."""

from extensions.drafting.crossing import crossings, extend_line, trim_line
from extensions.drafting.drawing import (
    Entity,
    arc_entity,
    circle_entity,
    line_entity,
    point_entity,
)
from extensions.drafting.ids import LayerId
from extensions.sdf.vector import V3, distance, v3
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _line(ax: Float64, ay: Float64, bx: Float64, by: Float64) -> Entity:
    return line_entity(ZERO, v3(ax, ay, 0), v3(bx, by, 0))


def _circle(x: Float64, radius: Float64) raises -> Entity:
    return circle_entity(ZERO, v3(x, 0, 0), radius)


def _at(p: V3, x: Float64, y: Float64) raises:
    assert_true(distance(p, v3(x, y, 0)) < 1.0e-9, String(p.x, ", ", p.y))


def test_crossings_of_lines() raises:
    var flat = _line(0, 0, 10, 0)
    var one = crossings(flat, _line(3, -1, 3, 1))
    assert_equal(len(one), 1)
    _at(one[0], 3, 0)
    assert_equal(len(crossings(flat, _line(3, 1, 3, 2))), 0)
    assert_equal(len(crossings(flat, _line(0, 1, 10, 1))), 0)


def test_crossings_of_circles() raises:
    var flat = _line(0, 0, 10, 0)
    var circle = _circle(5, 2)
    var two = crossings(flat, circle)
    assert_equal(len(two), 2)
    _at(two[0], 3, 0)
    _at(two[1], 7, 0)
    assert_equal(len(crossings(circle, _line(0, 2, 10, 2))), 1)
    assert_equal(len(crossings(circle, _line(0, 3, 10, 3))), 0)
    # The arc keeps only the right side of the circle.
    var arc = arc_entity(
        ZERO,
        v3(5, 0, 0),
        2.0,
        Angle64(-90, DEGREE64),
        Angle64(90, DEGREE64),
    )
    var right = crossings(flat, arc)
    assert_equal(len(right), 1)
    _at(right[0], 7, 0)
    var pair = crossings(circle, _circle(8, 2))
    assert_equal(len(pair), 2)
    assert_almost_equal(pair[0].x, 6.5)
    assert_almost_equal(pair[0].y, -pair[1].y)
    assert_equal(len(crossings(circle, _circle(9, 2))), 1)
    assert_equal(len(crossings(circle, circle)), 0)
    assert_equal(len(crossings(circle, _circle(20, 1))), 0)


def test_crossing_refusals() raises:
    var flat = _line(0, 0, 10, 0)
    with assert_raises(contains="need lines, circles or arcs"):
        _ = crossings(flat, point_entity(ZERO, v3(0, 0, 0)))
    with assert_raises(contains="has a length"):
        _ = crossings(flat, _line(1, 1, 1, 1))


def test_trim() raises:
    var line = _line(0, 0, 10, 0)
    var circle = _circle(5, 2)
    var both = trim_line(line, circle, v3(5, 0, 0))
    assert_equal(len(both), 2)
    _at(both[0].points[1], 3, 0)
    _at(both[1].points[0], 7, 0)
    var left = trim_line(line, circle, v3(1, 0, 0))
    assert_equal(len(left), 1)
    _at(left[0].points[0], 3, 0)
    with assert_raises(contains="does not cut"):
        _ = trim_line(line, _line(12, -1, 12, 1), v3(1, 0, 0))
    # A cut at an end removes nothing.
    with assert_raises(contains="does not cut"):
        _ = trim_line(line, _line(10, -1, 10, 1), v3(1, 0, 0))
    with assert_raises(contains="needs a line"):
        _ = trim_line(circle, line, v3(0, 0, 0))


def test_extend() raises:
    var line = _line(0, 0, 10, 0)
    var wall = _line(12, -1, 12, 1)
    _at(extend_line(line, wall, v3(9, 0, 0)).points[1], 12, 0)
    with assert_raises(contains="does not reach"):
        _ = extend_line(line, wall, v3(1, 0, 0))
    with assert_raises(contains="does not reach"):
        _ = extend_line(line, _line(12, 1, 12, 2), v3(9, 0, 0))
    # The nearer side of the ring is the limit.
    _at(extend_line(line, _circle(-5, 2), v3(1, 0, 0)).points[0], -3, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
