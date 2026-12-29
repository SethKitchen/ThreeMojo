# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Offsets, corners, exploded polylines, arrays and measures."""

from extensions.drafting.construct import (
    chamfer_lines,
    entity_length,
    exploded_polyline,
    fillet_lines,
    grid_array,
    offset_entity,
    polar_array,
    polyline_area,
)
from extensions.drafting.drawing import (
    Entity,
    circle_entity,
    line_entity,
    point_entity,
    polyline_entity,
)
from extensions.drafting.ids import ARC_ENTITY, LINE_ENTITY, LayerId
from extensions.sdf.vector import V3, distance, v3
from std.math import pi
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


def _straight(var points: List[V3], closed: Bool) raises -> Entity:
    var bulges = List[Float64](length=len(points), fill=0.0)
    return polyline_entity(ZERO, points^, bulges^, closed)


def _at(p: V3, x: Float64, y: Float64) raises:
    assert_true(distance(p, v3(x, y, 0)) < 1.0e-9, String(p.x, ", ", p.y))


def _slot() raises -> Entity:
    """Return a 4 by 2 rectangle with a half circle at its right end."""
    var out = _straight(
        [v3(0, 0, 0), v3(4, 0, 0), v3(4, 2, 0), v3(0, 2, 0)], True
    )
    out.bulges[1] = 1.0
    return out^


def test_offset() raises:
    _at(offset_entity(_line(0, 0, 4, 0), 1.0).points[1], 4, 1)
    var circle = circle_entity(ZERO, v3(0, 0, 0), 2.0)
    assert_almost_equal(offset_entity(circle, -0.5).radius, 1.5)
    var points: List[V3] = [v3(0, 0, 0), v3(4, 0, 0), v3(4, 4, 0), v3(0, 4, 0)]
    var inner = offset_entity(_straight(points.copy(), True), 1.0)
    _at(inner.points[0], 1, 1)
    _at(inner.points[2], 3, 3)
    var open = offset_entity(_straight(points^, False), 1.0)
    _at(open.points[0], 0, 1)
    _at(open.points[3], 0, 3)


def test_offset_refusals() raises:
    with assert_raises(contains="larger than the radius"):
        _ = offset_entity(circle_entity(ZERO, v3(0, 0, 0), 2.0), -2.0)
    with assert_raises(contains="no bulges"):
        _ = offset_entity(_slot(), 1.0)
    with assert_raises(contains="needs a line, a circle"):
        _ = offset_entity(point_entity(ZERO, v3(0, 0, 0)), 1.0)
    with assert_raises(contains="have a length"):
        _ = offset_entity(_line(1, 1, 1, 1), 1.0)
    var back = _straight([v3(0, 0, 0), v3(4, 0, 0), v3(1, 0, 0)], False)
    with assert_raises(contains="straight back"):
        _ = offset_entity(back, 1.0)
    with assert_raises(contains="two points"):
        _ = offset_entity(_straight([v3(0, 0, 0)], False), 1.0)


def test_corners() raises:
    var a = _line(0, 0, 10, 0)
    var b = _line(10, 10, 10, 2)
    var round = fillet_lines(a, b, 2.0)
    assert_equal(len(round), 3)
    _at(round[0].points[1], 8, 0)
    _at(round[1].points[1], 10, 2)
    _at(round[2].points[0], 8, 2)
    assert_almost_equal(entity_length(round[2]), pi)
    # The other order gives the same arc.
    var other = fillet_lines(b, a, 2.0)
    _at(other[2].points[0], 8, 2)
    assert_almost_equal(entity_length(other[2]), pi)
    # Lines that leave the corner at their first ends.
    var c = fillet_lines(_line(0, 0, 9, 0), _line(0, 0, 0, 9), 1.0)
    _at(c[2].points[0], 1, 1)
    var sharp = fillet_lines(a, b, 0.0)
    assert_equal(len(sharp), 2)
    _at(sharp[1].points[1], 10, 0)
    var cut = chamfer_lines(a, b, 1.0, 3.0)
    _at(cut[2].points[0], 9, 0)
    _at(cut[2].points[1], 10, 3)
    with assert_raises(contains="no corner"):
        _ = fillet_lines(a, _line(0, 1, 10, 1), 1.0)
    with assert_raises(contains="too short"):
        _ = fillet_lines(a, b, 11.0)
    with assert_raises(contains="radius must not"):
        _ = fillet_lines(a, b, -1.0)
    with assert_raises(contains="distance must not"):
        _ = chamfer_lines(a, b, -1.0, 1.0)


def test_explode_and_measure() raises:
    var slot = _slot()
    var parts = exploded_polyline(slot)
    assert_equal(len(parts), 4)
    assert_true(parts[0].kind == LINE_ENTITY and parts[1].kind == ARC_ENTITY)
    _at(parts[1].points[0], 4, 1)
    assert_almost_equal(entity_length(slot), 10.0 + pi)
    assert_almost_equal(polyline_area(slot), 8.0 + 0.5 * pi)
    slot.bulges[1] = -1.0
    assert_almost_equal(entity_length(slot), 10.0 + pi)
    assert_almost_equal(polyline_area(slot), 8.0 - 0.5 * pi)
    # An open polyline does not use the bulge of its last vertex.
    slot.bulges[1] = 0.0
    slot.bulges[3] = 1.0
    slot.closed = False
    assert_almost_equal(polyline_area(slot), 8.0)
    assert_equal(len(exploded_polyline(slot)), 3)
    slot.points[1] = slot.points[0]
    slot.bulges[0] = 1.0
    assert_equal(len(exploded_polyline(slot)), 2)
    assert_almost_equal(
        entity_length(circle_entity(ZERO, v3(0, 0, 0), 1.0)), 2.0 * pi
    )
    var point = point_entity(ZERO, v3(0, 0, 0))
    with assert_raises(contains="no length"):
        _ = entity_length(point)
    with assert_raises(contains="has segments"):
        _ = exploded_polyline(point)
    with assert_raises(contains="has an area"):
        _ = polyline_area(point)


def test_arrays() raises:
    var point = point_entity(ZERO, v3(1, 0, 0))
    var grid = grid_array(point, 3, 2, v3(2, 0, 0), v3(0, 5, 0))
    assert_equal(len(grid), 6)
    _at(grid[0].points[0], 1, 0)
    _at(grid[5].points[0], 5, 5)
    var ring = polar_array(point, 4, v3(0, 0, 0), Angle64(90, DEGREE64))
    assert_equal(len(ring), 4)
    _at(ring[2].points[0], -1, 0)
    with assert_raises(contains="one copy"):
        _ = grid_array(point, 0, 1, v3(1, 0, 0), v3(0, 1, 0))
    with assert_raises(contains="one copy"):
        _ = polar_array(point, 0, v3(0, 0, 0), Angle64(90, DEGREE64))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
