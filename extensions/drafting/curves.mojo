# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Curve arithmetic for drawings: spline points and the loops of a hatch.

A loop is a closed chain of vertices. Each vertex has a bulge for the
segment after it, as a polyline has. A drawing file can give a loop as
edges: lines, arcs, arcs of an ellipse and splines. The functions here
turn one edge into vertices. Each one appends the start of its edge and
the points along it, and not its end. The next edge of the loop starts
there.

An arc becomes one or two bulged segments, which keep its shape. An arc
of an ellipse and a spline become straight segments: `ELLIPSE_CHORDS`
for a full turn, and `SPAN_CHORDS` for each knot span.
"""

from extensions.sdf.vector import V3, v3
from std.math import atan2, ceil, cos, pi, sin, sqrt, tan
from units.si import Angle64, RADIAN

comptime ELLIPSE_CHORDS = 32
"""How many chords stand for a full turn of an ellipse in a loop."""
comptime SPAN_CHORDS = 8
"""How many chords stand for one knot span of a spline in a loop."""


def curve_point(
    degree: Int,
    knots: List[Float64],
    points: List[V3],
    weights: List[Float64],
    u: Float64,
) -> V3:
    """Return the point of a spline at a parameter.

    Args:
        degree: The degree. At least one, and below the point count.
        knots: The knots: the point count and the degree and one.
        points: The control points.
        weights: One weight for each control point, or no weights.
        u: The parameter. A value outside the range of the curve is
            moved to its nearer end.

    Returns:
        The point, from de Boor's method. A rational spline is worked in
        homogeneous coordinates.
    """
    var p = degree
    var n = len(points)
    var t = u
    if t < knots[p]:
        t = knots[p]
    if t > knots[n]:
        t = knots[n]
    var k = p
    while k < n - 1 and knots[k + 1] <= t:
        k += 1
    var x = List[Float64]()
    var y = List[Float64]()
    var z = List[Float64]()
    var w = List[Float64]()
    for j in range(p + 1):  # pragma: no branch
        var index = j + k - p
        var weight = 1.0
        if len(weights) > 0:
            weight = weights[index]
        x.append(points[index].x * weight)
        y.append(points[index].y * weight)
        z.append(points[index].z * weight)
        w.append(weight)
    for r in range(1, p + 1):  # pragma: no branch
        var j = p
        while j >= r:
            var index = j + k - p
            var span = knots[index + p - r + 1] - knots[index]
            var alpha = 0.0
            if span > 0.0:
                alpha = (t - knots[index]) / span
            x[j] = (1.0 - alpha) * x[j - 1] + alpha * x[j]
            y[j] = (1.0 - alpha) * y[j - 1] + alpha * y[j]
            z[j] = (1.0 - alpha) * z[j - 1] + alpha * z[j]
            w[j] = (1.0 - alpha) * w[j - 1] + alpha * w[j]
            j -= 1
    return v3(x[p] / w[p], y[p] / w[p], z[p] / w[p])


struct FitCurve(Copyable, Movable):
    """A cubic spline that goes through fit points."""

    var knots: List[Float64]
    """The knots: the fit point count and six."""
    var points: List[V3]
    """The control points: the fit point count and two."""

    def __init__(out self):
        """Create a curve with no knots and no points."""
        self.knots = List[Float64]()
        self.points = List[V3]()


comptime CHORD_KNOTS = 0
"""Knots at the distances between the fit points."""
comptime ROOT_KNOTS = 1
"""Knots at the square roots of the distances between the fit points."""
comptime EVEN_KNOTS = 2
"""Knots at equal steps."""


def _has_length(v: V3) -> Bool:
    """Return whether a vector is not the zero vector."""
    return v.x != 0.0 or v.y != 0.0 or v.z != 0.0


def fit_curve(
    fits: List[V3], spacing: Int, start: V3, end: V3
) raises -> FitCurve:
    """Return the cubic spline through fit points.

    The curve has one knot at each fit point. An end with a tangent
    leaves in that direction, at that speed. An end with no tangent has
    no curvature.

    Args:
        fits: The fit points. Two or more, and no two in a row at one
            place.
        spacing: `CHORD_KNOTS`, `ROOT_KNOTS` or `EVEN_KNOTS`.
        start: The derivative at the first point, or the zero vector.
        end: The derivative at the last point, or the zero vector.

    Returns:
        The knots and the control points of a spline of degree three.

    Raises:
        Error: If there are fewer than two fit points, or two fit points
            in a row are at one place.
    """
    var n = len(fits)
    if n < 2:
        raise Error("A fitted spline needs two fit points or more")
    var out = FitCurve()
    out.knots = List[Float64](length=n + 6, fill=0.0)
    for index in range(1, n):  # pragma: no branch
        var dx = fits[index].x - fits[index - 1].x
        var dy = fits[index].y - fits[index - 1].y
        var dz = fits[index].z - fits[index - 1].z
        var step = sqrt(dx * dx + dy * dy + dz * dz)
        if not step > 0.0:
            raise Error("A fitted spline has two fit points at one place")
        if spacing == ROOT_KNOTS:
            step = sqrt(step)
        elif spacing == EVEN_KNOTS:
            step = 1.0
        out.knots[index + 3] = out.knots[index + 2] + step
    for index in range(n + 3, n + 6):  # pragma: no branch
        out.knots[index] = out.knots[n + 2]
    ref knots = out.knots
    var step_start = knots[4]
    var step_end = knots[n + 2] - knots[n + 1]
    var span_start = knots[5]
    var span_end = knots[n + 2] - knots[n]
    # One row for each fit point. Three control points have a part in
    # each row, so the rows are solved in one pass down and one pass up.
    var x = List[Float64](length=n + 2, fill=0.0)
    var y = List[Float64](length=n + 2, fill=0.0)
    var z = List[Float64](length=n + 2, fill=0.0)
    var upper = List[Float64](length=n, fill=0.0)
    for index in range(n):  # pragma: no branch
        var a: List[Float64] = [0.0, 1.0, 0.0, 0.0]
        var vx = fits[index].x - fits[0].x
        var vy = fits[index].y - fits[0].y
        var vz = fits[index].z - fits[0].z
        if index == 0 or index == n - 1:
            var last = index != 0
            var step = step_end if last else step_start
            var tangent = end if last else start
            if _has_length(tangent):
                var derivative = (-step if last else step) / 3.0
                vx += derivative * tangent.x
                vy += derivative * tangent.y
                vz += derivative * tangent.z
            else:
                var span = span_end if last else span_start
                a[0 if last else 2] = -step / span
                a[1] += step / span
        else:
            # The three basis functions that are not zero at this knot.
            var span = index + 3
            a[0] = 1.0
            a[1] = 0.0
            for d in range(1, 4):
                var saved = 0.0
                for k in range(d):  # pragma: no branch
                    var low = knots[span + k + 1 - d]
                    var high = knots[span + k + 1]
                    var weight = a[k] / (high - low)
                    a[k] = saved + (high - knots[span]) * weight
                    saved = (knots[span] - low) * weight
                a[d] = saved
        if index > 0:
            a[1] -= a[0] * upper[index - 1]
            vx -= a[0] * x[index]
            vy -= a[0] * y[index]
            vz -= a[0] * z[index]
        upper[index] = a[2] / a[1]
        x[index + 1] = vx / a[1]
        y[index + 1] = vy / a[1]
        z[index + 1] = vz / a[1]
    var row = n - 1
    while row > 0:
        x[row] -= upper[row - 1] * x[row + 1]
        y[row] -= upper[row - 1] * y[row + 1]
        z[row] -= upper[row - 1] * z[row + 1]
        row -= 1
    for index in range(n + 1):  # pragma: no branch
        out.points.append(
            v3(x[index] + fits[0].x, y[index] + fits[0].y, z[index] + fits[0].z)
        )
    if _has_length(end):
        out.points[n] = v3(
            fits[n - 1].x - step_end / 3.0 * end.x,
            fits[n - 1].y - step_end / 3.0 * end.y,
            fits[n - 1].z - step_end / 3.0 * end.z,
        )
    out.points.append(fits[n - 1])
    return out^


def polar_parameter(angle: Angle64, ratio: Float64) -> Angle64:
    """Return the parameter of an ellipse at a polar angle.

    Args:
        angle: The angle from the major axis to the point, seen from the
            center.
        ratio: The minor axis divided by the major axis. Above zero.

    Returns:
        The parameter, with the same count of full turns as the angle.
    """
    var a = angle.to(RADIAN)
    var c = cos(a)
    var s = sin(a)
    return Angle64(
        a + atan2((1.0 - ratio) * s * c, ratio * c * c + s * s), RADIAN
    )


def turn_between(start: Float64, end: Float64) -> Float64:
    """Return the counterclockwise angle from one angle to another.

    Args:
        start: The first angle, in radians.
        end: The second angle, in radians.

    Returns:
        The angle, above zero and at most one turn. One turn when the
        angles are too large to tell their difference.
    """
    var whole = 2.0 * pi
    var sweep = end - start
    if sweep > 0.0 and sweep <= whole:
        return sweep
    # A loop that adds turns would not end on the angles of a bad file.
    sweep -= whole * (ceil(sweep / whole) - 1.0)
    if sweep > 0.0 and sweep <= whole:
        return sweep
    return whole


def _turn(start: Angle64, end: Angle64, ccw: Bool) -> Float64:
    """Return the signed angle of an edge, to a full turn at most."""
    var sweep = turn_between(start.to(RADIAN), end.to(RADIAN))
    return sweep if ccw else -sweep


def loop_arc(
    mut points: List[V3],
    mut bulges: List[Float64],
    center: V3,
    radius: Float64,
    start: Angle64,
    end: Angle64,
    ccw: Bool,
):
    """Append an arc edge to a loop.

    Args:
        points: The vertices of the loop.
        bulges: The bulge after each vertex.
        center: The center of the arc.
        radius: The radius.
        start: The angle where the arc starts.
        end: The angle where the arc ends.
        ccw: Whether the arc goes counterclockwise. A clockwise arc has
            its two angles measured clockwise, as a drawing file has.
    """
    var turn = _turn(start, end, ccw)
    var first = start.to(RADIAN) if ccw else -start.to(RADIAN)
    var pieces = 1 if abs(turn) <= pi else 2
    for piece in range(pieces):  # pragma: no branch
        var angle = first + turn * Float64(piece) / Float64(pieces)
        points.append(
            v3(
                center.x + radius * cos(angle),
                center.y + radius * sin(angle),
                center.z,
            )
        )
        bulges.append(tan(turn / Float64(4 * pieces)))


def loop_ellipse(
    mut points: List[V3],
    mut bulges: List[Float64],
    center: V3,
    major: V3,
    ratio: Float64,
    start: Angle64,
    end: Angle64,
    ccw: Bool,
):
    """Append an edge that is an arc of an ellipse to a loop.

    Args:
        points: The vertices of the loop.
        bulges: The bulge after each vertex.
        center: The center of the ellipse.
        major: The vector from the center to one end of the major axis.
        ratio: The minor axis divided by the major axis.
        start: The parameter where the edge starts.
        end: The parameter where the edge ends.
        ccw: Whether the edge goes counterclockwise. A clockwise edge
            has its two parameters measured clockwise.
    """
    var turn = _turn(start, end, ccw)
    var first = start.to(RADIAN) if ccw else -start.to(RADIAN)
    var count = Int(ceil(Float64(ELLIPSE_CHORDS) * abs(turn) / (2.0 * pi)))
    for index in range(count):  # pragma: no branch
        var t = first + turn * Float64(index) / Float64(count)
        var c = cos(t)
        var s = sin(t) * ratio
        points.append(
            v3(
                center.x + major.x * c - major.y * s,
                center.y + major.y * c + major.x * s,
                center.z,
            )
        )
        bulges.append(0.0)


def loop_curve(
    mut points: List[V3],
    mut bulges: List[Float64],
    degree: Int,
    knots: List[Float64],
    controls: List[V3],
    weights: List[Float64],
) raises:
    """Append a spline edge to a loop.

    Args:
        points: The vertices of the loop.
        bulges: The bulge after each vertex.
        degree: The degree of the spline.
        knots: The knots.
        controls: The control points.
        weights: One weight for each control point, or no weights.

    Raises:
        Error: If the degree is below one, the counts do not agree, or a
            weight is not above zero.
    """
    var n = len(controls)
    if degree < 1 or n <= degree or len(knots) != n + degree + 1:
        raise Error("A spline edge has counts that do not agree")
    if len(weights) != 0 and len(weights) != n:
        raise Error("A spline edge needs one weight for each control point")
    for index in range(len(weights)):
        if not weights[index] > 0.0:
            raise Error("A spline edge weight must be above zero")
    for k in range(degree, n):  # pragma: no branch
        var span = knots[k + 1] - knots[k]
        if span > 0.0:
            for step in range(SPAN_CHORDS):  # pragma: no branch
                var u = knots[k] + span * Float64(step) / Float64(SPAN_CHORDS)
                points.append(curve_point(degree, knots, controls, weights, u))
                bulges.append(0.0)
