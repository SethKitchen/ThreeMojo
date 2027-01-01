# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Make new entities from the entities of a drawing.

`offset_entity` returns a parallel copy. `fillet_lines` and
`chamfer_lines` join two lines at a corner. `exploded_polyline` returns
the lines and arcs of a polyline. `grid_array` and `polar_array` return
copies in a pattern. `entity_length` and `polyline_area` measure.

The functions work in the plane. They read x and y, and a result has the
z of the entity that it comes from.
"""

from extensions.drafting.crossing import (
    along_line,
    flat_distance,
    line_meeting,
    require_line,
)
from extensions.drafting.curves import turn_between
from extensions.drafting.drawing import Entity, arc_entity, line_entity
from extensions.drafting.edit import (
    move_placement,
    placed_entity,
    turn_placement,
)
from extensions.drafting.ids import (
    ARC_ENTITY,
    CIRCLE_ENTITY,
    LINE_ENTITY,
    POLYLINE_ENTITY,
)
from extensions.sdf.vector import V3, v3
from std.math import atan, atan2, pi, sin, tan
from units.si import Angle64, RADIAN


def offset_entity(entity: Entity, by: Float64) raises -> Entity:
    """Return a parallel copy of an entity.

    Args:
        entity: A line, a circle, an arc, or a polyline with no bulges.
        by: The distance. A line or a polyline goes to its left side
            when it is above zero. A circle or an arc becomes larger.

    Returns:
        The copy.

    Raises:
        Error: If a radius would not be above zero, a polyline has a
            bulge, a segment has no length or turns straight back, or
            the entity has another kind.
    """
    var out = entity.copy()
    if entity.kind == CIRCLE_ENTITY or entity.kind == ARC_ENTITY:
        out.radius = entity.radius + by
        if not out.radius > 0.0:
            raise Error("The offset is larger than the radius")
        return out^
    if entity.kind != LINE_ENTITY and entity.kind != POLYLINE_ENTITY:
        raise Error("An offset needs a line, a circle, an arc or a polyline")
    for index in range(len(entity.bulges)):
        if entity.bulges[index] != 0.0:
            raise Error("An offset needs a polyline with no bulges")
    var count = len(entity.points)
    if count < 2:
        raise Error("An offset needs two points or more")
    var closed = entity.closed and count > 2
    var normals = List[V3]()
    for index in range(count if closed else count - 1):  # pragma: no branch
        var a = entity.points[index]
        var b = entity.points[(index + 1) % count]
        var size = flat_distance(a, b)
        if not size > 0.0:
            raise Error("An offset needs segments that have a length")
        normals.append(v3((a.y - b.y) / size, (b.x - a.x) / size, 0.0))
    var last = len(normals) - 1
    for index in range(count):  # pragma: no branch
        var before = index - 1
        if before < 0:
            before = last if closed else 0
        var m = normals[before]
        var n = normals[min(index, last)]
        # The corner is where the two moved segments meet.
        var fit = 1.0 + m.x * n.x + m.y * n.y
        if fit <= 1.0e-9:
            raise Error("An offset polyline must not turn straight back")
        var p = entity.points[index]
        out.points[index] = v3(
            p.x + by * (m.x + n.x) / fit, p.y + by * (m.y + n.y) / fit, p.z
        )
    return out^


def _toward(a: V3, b: V3) -> V3:
    """Return the unit vector in the plane from one point to another."""
    var size = flat_distance(a, b)
    return v3((b.x - a.x) / size, (b.y - a.y) / size, 0.0)


struct Corner(Copyable, Movable):
    """The place where two lines meet when each goes on past its ends."""

    var at: V3
    """The point where the lines meet."""
    var first: V3
    """The unit vector from that point along the first line."""
    var second: V3
    """The unit vector from that point along the second line."""
    var first_end: Int
    """The index of the first line's end that is nearer to the point."""
    var second_end: Int
    """The index of the second line's end that is nearer to the point."""

    def __init__(out self, first: Entity, second: Entity) raises:
        """Find the corner of two lines.

        Args:
            first: The first line.
            second: The second line.

        Raises:
            Error: If an entity is not a line with a length, or the lines
                are parallel.
        """
        require_line(first)
        require_line(second)
        var meet = line_meeting(first, second)
        if len(meet) == 0:
            raise Error("Parallel lines have no corner")
        self.at = meet[0]
        self.first_end = 1 if along_line(first, meet[0]) >= 0.5 else 0
        self.second_end = 1 if along_line(second, meet[0]) >= 0.5 else 0
        self.first = _toward(meet[0], first.points[1 - self.first_end])
        self.second = _toward(meet[0], second.points[1 - self.second_end])


def _cut_back(
    line: Entity, end: Int, corner: V3, along: V3, by: Float64
) raises -> Entity:
    """Return a line whose end is at a distance from a corner."""
    if by >= flat_distance(corner, line.points[1 - end]):
        raise Error("A line is too short for this corner")
    var out = line.copy()
    out.points[end] = v3(
        corner.x + along.x * by, corner.y + along.y * by, line.points[end].z
    )
    return out^


def chamfer_lines(
    first: Entity, second: Entity, first_cut: Float64, second_cut: Float64
) raises -> List[Entity]:
    """Return two lines joined by a straight cut across their corner.

    Args:
        first: The first line.
        second: The second line.
        first_cut: The distance from the corner along the first line.
        second_cut: The distance from the corner along the second line.

    Returns:
        The two lines and then the cut. No cut when both distances are
        zero: the lines then meet at the corner.

    Raises:
        Error: If a distance is below zero, the lines are parallel, or a
            line is too short.
    """
    if not (first_cut >= 0.0 and second_cut >= 0.0):
        raise Error("A chamfer distance must not be below zero")
    var corner = Corner(first, second)
    var a = _cut_back(
        first, corner.first_end, corner.at, corner.first, first_cut
    )
    var b = _cut_back(
        second, corner.second_end, corner.at, corner.second, second_cut
    )
    var out: List[Entity] = [a.copy(), b.copy()]
    if first_cut > 0.0 or second_cut > 0.0:
        out.append(
            line_entity(
                first.layer,
                a.points[corner.first_end],
                b.points[corner.second_end],
            )
        )
    return out^


def fillet_lines(
    first: Entity, second: Entity, radius: Float64
) raises -> List[Entity]:
    """Return two lines joined by an arc that touches both.

    Args:
        first: The first line.
        second: The second line.
        radius: The radius of the arc. Zero makes the lines meet.

    Returns:
        The two lines and then the arc. No arc when the radius is zero.

    Raises:
        Error: If the radius is below zero, the lines are parallel, or a
            line is too short.
    """
    if not radius >= 0.0:
        raise Error("A fillet radius must not be below zero")
    var corner = Corner(first, second)
    var u = corner.first
    var v = corner.second
    var half = 0.5 * atan2(abs(u.x * v.y - u.y * v.x), u.x * v.x + u.y * v.y)
    var cut = radius / tan(half)
    var out = chamfer_lines(first, second, cut, cut)
    if radius == 0.0:
        return out^
    _ = out.pop()
    # The center is on the line that cuts the corner in two.
    var middle = _toward(v3(0.0, 0.0, 0.0), v3(u.x + v.x, u.y + v.y, 0.0))
    var reach = radius / sin(half)
    var p = out[0].points[corner.first_end]
    var q = out[1].points[corner.second_end]
    var center = v3(
        corner.at.x + middle.x * reach, corner.at.y + middle.y * reach, p.z
    )
    var start = atan2(p.y - center.y, p.x - center.x)
    var end = atan2(q.y - center.y, q.x - center.x)
    if turn_between(start, end) > pi:
        swap(start, end)
    out.append(
        arc_entity(
            first.layer,
            center,
            radius,
            Angle64(start, RADIAN),
            Angle64(end, RADIAN),
        )
    )
    return out^


def exploded_polyline(polyline: Entity) raises -> List[Entity]:
    """Return the lines and arcs of a polyline.

    Args:
        polyline: The polyline.

    Returns:
        A line for each segment with no bulge and an arc for each other.
        A bulged segment with no length is not kept.

    Raises:
        Error: If the entity is not a polyline.
    """
    if polyline.kind != POLYLINE_ENTITY:
        raise Error("Only a polyline has segments")
    var count = len(polyline.points)
    var out = List[Entity]()
    for index in range(count if polyline.closed and count > 1 else count - 1):
        var a = polyline.points[index]
        var b = polyline.points[(index + 1) % count]
        var bulge = polyline.bulges[index]
        if bulge == 0.0:
            out.append(line_entity(polyline.layer, a, b))
            continue
        var chord = flat_distance(a, b)
        if chord == 0.0:
            continue
        var lift = (1.0 - bulge * bulge) / (4.0 * bulge)
        var center = v3(
            0.5 * (a.x + b.x) - (b.y - a.y) * lift,
            0.5 * (a.y + b.y) + (b.x - a.x) * lift,
            a.z,
        )
        var start = atan2(a.y - center.y, a.x - center.x)
        var end = atan2(b.y - center.y, b.x - center.x)
        if bulge < 0.0:
            swap(start, end)
        out.append(
            arc_entity(
                polyline.layer,
                center,
                chord * (1.0 + bulge * bulge) / (4.0 * abs(bulge)),
                Angle64(start, RADIAN),
                Angle64(end, RADIAN),
            )
        )
    return out^


def grid_array(
    entity: Entity, columns: Int, rows: Int, across: V3, up: V3
) raises -> List[Entity]:
    """Return copies of an entity in columns and rows.

    Args:
        entity: The entity.
        columns: How many copies go along `across`.
        rows: How many copies go along `up`.
        across: The vector from one column to the next.
        up: The vector from one row to the next.

    Returns:
        The copies, one row after another. The first is at the entity.

    Raises:
        Error: If a count is below one.
    """
    if columns < 1 or rows < 1:
        raise Error("An array needs one copy or more in each direction")
    var out = List[Entity]()
    for row in range(rows):  # pragma: no branch
        for column in range(columns):  # pragma: no branch
            var i = Float64(column)
            var j = Float64(row)
            var by = v3(
                i * across.x + j * up.x,
                i * across.y + j * up.y,
                i * across.z + j * up.z,
            )
            out.append(placed_entity(entity, move_placement(by)))
    return out^


def polar_array(
    entity: Entity, count: Int, center: V3, step: Angle64
) raises -> List[Entity]:
    """Return copies of an entity turned about a center.

    Args:
        entity: The entity.
        count: How many copies to return.
        center: The center.
        step: The angle from one copy to the next.

    Returns:
        The copies. The first is at the entity.

    Raises:
        Error: If the count is below one.
    """
    if count < 1:
        raise Error("A polar array needs one copy or more")
    var out = List[Entity]()
    for index in range(count):  # pragma: no branch
        var angle = Angle64(Float64(index) * step.to(RADIAN), RADIAN)
        out.append(placed_entity(entity, turn_placement(center, angle)))
    return out^


def entity_length(entity: Entity) raises -> Float64:
    """Return the length of an entity in the plane.

    Args:
        entity: A line, a circle, an arc or a polyline.

    Returns:
        The length, in drawing units.

    Raises:
        Error: If the entity has another kind.
    """
    if entity.kind == LINE_ENTITY:
        return flat_distance(entity.points[0], entity.points[1])
    if entity.kind == CIRCLE_ENTITY:
        return 2.0 * pi * entity.radius
    if entity.kind == ARC_ENTITY:
        return entity.radius * turn_between(
            entity.start.to(RADIAN), entity.end.to(RADIAN)
        )
    if entity.kind != POLYLINE_ENTITY:
        raise Error("This entity has no length that is measured")
    var parts = exploded_polyline(entity)
    var total = 0.0
    for index in range(len(parts)):
        total += entity_length(parts[index])
    return total


def polyline_area(polyline: Entity) raises -> Float64:
    """Return the area inside a polyline that does not cross itself.

    Args:
        polyline: The polyline. An open one is closed by a straight line.

    Returns:
        The area, in square drawing units. Not below zero.

    Raises:
        Error: If the entity is not a polyline.
    """
    if polyline.kind != POLYLINE_ENTITY:
        raise Error("Only a polyline has an area that is measured")
    var count = len(polyline.points)
    var area = 0.0
    for index in range(count):
        var a = polyline.points[index]
        var b = polyline.points[(index + 1) % count]
        area += 0.5 * (a.x * b.y - b.x * a.y)
        var bulge = polyline.bulges[index]
        if bulge == 0.0 or (index == count - 1 and not polyline.closed):
            continue
        # The part of a circle between the chord and its arc.
        var chord = flat_distance(a, b)
        var radius = chord * (1.0 + bulge * bulge) / (4.0 * abs(bulge))
        var sweep = 4.0 * atan(bulge)
        area += 0.5 * radius * radius * (sweep - sin(sweep))
    return abs(area)
