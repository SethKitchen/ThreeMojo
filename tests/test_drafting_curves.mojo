# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Curve arithmetic: spline points and the edges of a hatch loop."""

from extensions.drafting.curves import (
    CHORD_KNOTS,
    ELLIPSE_CHORDS,
    EVEN_KNOTS,
    ROOT_KNOTS,
    SPAN_CHORDS,
    curve_point,
    fit_curve,
    loop_arc,
    loop_curve,
    loop_ellipse,
    polar_parameter,
)
from extensions.sdf.vector import V3, v3
from std.math import atan, pi, sqrt, tan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
)
from units.si import Angle64, DEGREE64, RADIAN


def _near(p: V3, x: Float64, y: Float64, z: Float64) raises:
    assert_almost_equal(p.x, x, atol=1.0e-12)
    assert_almost_equal(p.y, y, atol=1.0e-12)
    assert_almost_equal(p.z, z, atol=1.0e-12)


def _degrees(value: Float64) -> Angle64:
    return Angle64(value, DEGREE64)


def _bend() -> List[V3]:
    return [v3(0.0, 0.0, 5.0), v3(1.0, 2.0, 5.0), v3(2.0, 0.0, 5.0)]


def test_curve_point() raises:
    var knots: List[Float64] = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0]
    var none = List[Float64]()
    _near(curve_point(2, knots, _bend(), none, 0.5), 1.0, 1.0, 5.0)
    _near(curve_point(2, knots, _bend(), none, -1.0), 0.0, 0.0, 5.0)
    _near(curve_point(2, knots, _bend(), none, 9.0), 2.0, 0.0, 5.0)
    var weights: List[Float64] = [1.0, 3.0, 1.0]
    # A heavy middle point pulls the curve to it.
    var pulled = curve_point(2, knots, _bend(), weights, 0.5)
    assert_almost_equal(pulled.x, 1.0)
    assert_almost_equal(pulled.y, 1.5)


def test_polar_parameter() raises:
    assert_almost_equal(polar_parameter(_degrees(45.0), 1.0).to(DEGREE64), 45.0)
    assert_almost_equal(
        polar_parameter(_degrees(45.0), 0.5).to(RADIAN), atan(2.0)
    )
    # A full turn stays a full turn.
    assert_almost_equal(
        polar_parameter(_degrees(360.0), 0.5).to(RADIAN), 2.0 * pi
    )
    assert_almost_equal(
        polar_parameter(_degrees(90.0), 0.25).to(DEGREE64), 90.0
    )


def test_loop_arc() raises:
    var points = List[V3]()
    var bulges = List[Float64]()
    var center = v3(1.0, 1.0, 4.0)
    loop_arc(points, bulges, center, 2.0, _degrees(0.0), _degrees(90.0), True)
    assert_equal(len(points), 1)
    _near(points[0], 3.0, 1.0, 4.0)
    assert_almost_equal(bulges[0], tan(pi / 8.0))
    # A clockwise arc has its angles measured clockwise.
    loop_arc(
        points, bulges, center, 2.0, _degrees(90.0), _degrees(180.0), False
    )
    assert_equal(len(points), 2)
    _near(points[1], 1.0, -1.0, 4.0)
    assert_almost_equal(bulges[1], -tan(pi / 8.0))
    # A full circle is two half circles.
    loop_arc(points, bulges, center, 2.0, _degrees(0.0), _degrees(360.0), True)
    assert_equal(len(points), 4)
    _near(points[2], 3.0, 1.0, 4.0)
    _near(points[3], -1.0, 1.0, 4.0)
    assert_almost_equal(bulges[2], 1.0)
    assert_almost_equal(bulges[3], 1.0)
    # An end below the start goes on through zero.
    loop_arc(points, bulges, center, 2.0, _degrees(270.0), _degrees(0.0), True)
    assert_equal(len(points), 5)
    _near(points[4], 1.0, -1.0, 4.0)
    # An end more than a turn above the start loses the whole turns.
    loop_arc(points, bulges, center, 2.0, _degrees(0.0), _degrees(450.0), True)
    assert_equal(len(points), 6)
    assert_almost_equal(bulges[5], tan(pi / 8.0))


def test_loop_ellipse() raises:
    var points = List[V3]()
    var bulges = List[Float64]()
    var center = v3(1.0, 1.0, 0.0)
    var major = v3(0.0, 4.0, 0.0)
    var zero = Angle64(0.0, RADIAN)
    loop_ellipse(
        points,
        bulges,
        center,
        major,
        0.5,
        zero,
        Angle64(2.0 * pi, RADIAN),
        True,
    )
    assert_equal(ELLIPSE_CHORDS, 32)
    assert_equal(len(points), 32)
    assert_equal(len(bulges), 32)
    _near(points[0], 1.0, 5.0, 0.0)
    # A quarter turn is the end of the minor axis.
    _near(points[8], -1.0, 1.0, 0.0)
    assert_almost_equal(bulges[8], 0.0)
    var back = List[V3]()
    loop_ellipse(
        back, bulges, center, major, 0.5, zero, Angle64(0.5 * pi, RADIAN), False
    )
    assert_equal(len(back), 8)
    var half = 0.5 * sqrt(2.0)
    _near(back[4], 1.0 + 2.0 * half, 1.0 + 4.0 * half, 0.0)


def test_loop_curve() raises:
    var points = List[V3]()
    var bulges = List[Float64]()
    var knots: List[Float64] = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0]
    var none = List[Float64]()
    loop_curve(points, bulges, 2, knots, _bend(), none)
    assert_equal(SPAN_CHORDS, 8)
    assert_equal(len(points), 8)
    assert_equal(len(bulges), 8)
    _near(points[0], 0.0, 0.0, 5.0)
    _near(points[4], 1.0, 1.0, 5.0)
    # A span of no length gives no vertices.
    var steps: List[Float64] = [0.0, 0.0, 0.0, 1.0, 1.0]
    var polygon = List[V3]()
    loop_curve(polygon, bulges, 1, steps, _bend(), none)
    assert_equal(len(polygon), 8)
    _near(polygon[0], 1.0, 2.0, 5.0)
    with assert_raises(contains="counts that do not agree"):
        loop_curve(points, bulges, 0, knots, _bend(), none)
    with assert_raises(contains="counts that do not agree"):
        loop_curve(points, bulges, 3, knots, _bend(), none)
    with assert_raises(contains="counts that do not agree"):
        loop_curve(points, bulges, 2, steps, _bend(), none)
    with assert_raises(contains="one weight for each control point"):
        var one: List[Float64] = [1.0]
        loop_curve(points, bulges, 2, knots, _bend(), one)
    with assert_raises(contains="weight must be above zero"):
        var bad: List[Float64] = [1.0, 0.0, 1.0]
        loop_curve(points, bulges, 2, knots, _bend(), bad)


def test_fit_curve() raises:
    var none = v3(0.0, 0.0, 0.0)
    var weights = List[Float64]()
    # Two points and two tangents: one segment with the two derivatives.
    var two: List[V3] = [v3(0.0, 0.0, 1.0), v3(4.0, 4.0, 1.0)]
    var one = fit_curve(two, EVEN_KNOTS, v3(3.0, 0.0, 0.0), v3(0.0, 3.0, 0.0))
    assert_equal(len(one.knots), 8)
    assert_equal(len(one.points), 4)
    assert_almost_equal(one.knots[3], 0.0)
    assert_almost_equal(one.knots[4], 1.0)
    _near(one.points[0], 0.0, 0.0, 1.0)
    _near(one.points[1], 1.0, 0.0, 1.0)
    _near(one.points[2], 4.0, 3.0, 1.0)
    _near(one.points[3], 4.0, 4.0, 1.0)
    # The curve goes through each fit point at its knot, with each
    # spacing of the knots and with and without tangents.
    var fits: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(1.0, 2.0, 0.0),
        v3(5.0, 3.0, 1.0),
        v3(6.0, -1.0, 2.0),
        v3(9.0, 0.0, 0.0),
    ]
    var spacings: List[Int] = [CHORD_KNOTS, ROOT_KNOTS, EVEN_KNOTS]
    for kind in range(3):
        for tangents in range(2):
            var start = v3(1.0, 1.0, 0.0) if tangents == 1 else none
            var end = v3(0.0, 2.0, 0.0) if tangents == 1 else none
            var curve = fit_curve(fits, spacings[kind], start, end)
            assert_equal(len(curve.knots), 11)
            assert_equal(len(curve.points), 7)
            for index in range(5):
                var on = curve_point(
                    3,
                    curve.knots,
                    curve.points,
                    weights,
                    curve.knots[index + 3],
                )
                assert_almost_equal(on.x, fits[index].x, atol=1.0e-9)
                assert_almost_equal(on.y, fits[index].y, atol=1.0e-9)
                assert_almost_equal(on.z, fits[index].z, atol=1.0e-9)
    var chords = fit_curve(fits, CHORD_KNOTS, none, none)
    assert_almost_equal(chords.knots[4], sqrt(5.0))
    var roots = fit_curve(fits, ROOT_KNOTS, none, none)
    assert_almost_equal(roots.knots[4], sqrt(sqrt(5.0)))
    assert_almost_equal(fit_curve(fits, EVEN_KNOTS, none, none).knots[10], 4.0)
    # Points on a line with no tangents give a straight curve.
    var line: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(2.0, 2.0, 0.0),
        v3(3.0, 3.0, 0.0),
    ]
    var straight = fit_curve(line, CHORD_KNOTS, none, none)
    for index in range(len(straight.points)):
        assert_almost_equal(
            straight.points[index].x, straight.points[index].y, atol=1.0e-12
        )
    with assert_raises(contains="two fit points or more"):
        var lone: List[V3] = [v3(0.0, 0.0, 0.0)]
        _ = fit_curve(lone, CHORD_KNOTS, none, none)
    with assert_raises(contains="two fit points at one place"):
        var twice: List[V3] = [v3(1.0, 1.0, 0.0), v3(1.0, 1.0, 0.0)]
        _ = fit_curve(twice, CHORD_KNOTS, none, none)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
