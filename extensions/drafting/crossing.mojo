# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Find where entities meet, and trim or extend a line there.

`crossings` returns the points where two lines, circles or arcs meet.
`trim_line` removes the picked part of a line. `extend_line` moves the
nearer end of a line to another entity.

The functions work in the plane. They read x and y, and a result has the
z of the first line that it comes from.
"""

from extensions.drafting.curves import turn_between
from extensions.drafting.drawing import Entity
from extensions.drafting.ids import ARC_ENTITY, CIRCLE_ENTITY, LINE_ENTITY
from extensions.sdf.vector import V3, v3
from std.math import atan2, pi, sqrt
from units.si import RADIAN

# How near a parameter must be to an end to count as on the entity.
comptime NEAR = 1.0e-9


def flat_distance(a: V3, b: V3) -> Float64:
    """Return the distance between two points in the plane.

    Args:
        a: A point.
        b: Another point. The z of both has no effect.

    Returns:
        The distance.
    """
    var dx = b.x - a.x
    var dy = b.y - a.y
    return sqrt(dx * dx + dy * dy)


def require_line(entity: Entity) raises:
    """Refuse an entity that is not a line with a length.

    Args:
        entity: The entity.

    Raises:
        Error: If the entity is not a line, or its ends are at one place
            in the plane.
    """
    if entity.kind != LINE_ENTITY:
        raise Error("This edit needs a line")
    if not flat_distance(entity.points[0], entity.points[1]) > 0.0:
        raise Error("This edit needs a line that has a length")


def along_line(line: Entity, p: V3) -> Float64:
    """Return the place of a point along a line.

    Args:
        line: The line. It must have a length.
        p: The point.

    Returns:
        Zero at the start of the line and one at its end.
    """
    var a = line.points[0]
    var dx = line.points[1].x - a.x
    var dy = line.points[1].y - a.y
    return ((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)


def _on(entity: Entity, p: V3) -> Bool:
    """Return whether a point of an entity's line or circle is on it."""
    if entity.kind == LINE_ENTITY:
        var t = along_line(entity, p)
        return t >= -NEAR and t <= 1.0 + NEAR
    if entity.kind == CIRCLE_ENTITY:
        return True
    var center = entity.points[0]
    var start = entity.start.to(RADIAN)
    var sweep = turn_between(start, entity.end.to(RADIAN))
    var at = turn_between(start, atan2(p.y - center.y, p.x - center.x))
    return at <= sweep + NEAR or at >= 2.0 * pi - NEAR


def line_meeting(a: Entity, b: Entity) -> List[V3]:
    """Return the point where two lines meet when they have no ends.

    Args:
        a: The first line.
        b: The second line.

    Returns:
        One point, or none when the lines are parallel.
    """
    var p = a.points[0]
    var q = b.points[0]
    var ux = a.points[1].x - p.x
    var uy = a.points[1].y - p.y
    var vx = b.points[1].x - q.x
    var vy = b.points[1].y - q.y
    var area = ux * vy - uy * vx
    var size = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
    var out = List[V3]()
    if abs(area) > 1.0e-12 * size:
        var t = ((q.x - p.x) * vy - (q.y - p.y) * vx) / area
        out.append(v3(p.x + t * ux, p.y + t * uy, p.z))
    return out^


def _pair(foot: V3, half: Float64, x: Float64, y: Float64) -> List[V3]:
    """Return the points on both sides of a foot, or the foot alone."""
    if half == 0.0:
        return [foot]
    return [
        v3(foot.x - half * x, foot.y - half * y, foot.z),
        v3(foot.x + half * x, foot.y + half * y, foot.z),
    ]


def _half_chord(radius: Float64, away: Float64) -> Float64:
    """Return half of a chord. Zero when the chord is a touching point."""
    var half = sqrt(max(radius * radius - away * away, 0.0))
    return 0.0 if half <= 1.0e-7 * radius else half


def _line_circle(line: Entity, center: V3, radius: Float64) -> List[V3]:
    """Return the points where a line without ends meets a circle."""
    var p = line.points[0]
    var size = flat_distance(p, line.points[1])
    var ux = (line.points[1].x - p.x) / size
    var uy = (line.points[1].y - p.y) / size
    var along = (center.x - p.x) * ux + (center.y - p.y) * uy
    var foot = v3(p.x + along * ux, p.y + along * uy, p.z)
    var away = flat_distance(foot, center)
    if away > radius * (1.0 + 1.0e-12):
        return List[V3]()
    return _pair(foot, _half_chord(radius, away), ux, uy)


def _circle_circle(a: Entity, b: Entity) -> List[V3]:
    """Return the points where two circles meet."""
    var p = a.points[0]
    var q = b.points[0]
    var gap = flat_distance(p, q)
    if gap == 0.0:
        return List[V3]()
    var squares = a.radius * a.radius - b.radius * b.radius
    var along = (gap * gap + squares) / (2.0 * gap)
    if abs(along) > a.radius * (1.0 + 1.0e-12):
        return List[V3]()
    var ux = (q.x - p.x) / gap
    var uy = (q.y - p.y) / gap
    var foot = v3(p.x + along * ux, p.y + along * uy, p.z)
    return _pair(foot, _half_chord(a.radius, along), uy, -ux)


def _require_curve(entity: Entity) raises:
    """Refuse an entity that `crossings` cannot use."""
    if entity.kind == LINE_ENTITY:
        require_line(entity)
    elif entity.kind != CIRCLE_ENTITY and entity.kind != ARC_ENTITY:
        raise Error("Crossings need lines, circles or arcs")


def _meet(a: Entity, b: Entity) raises -> List[V3]:
    """Return where two entities meet when each goes on past its ends."""
    _require_curve(a)
    _require_curve(b)
    if a.kind == LINE_ENTITY and b.kind == LINE_ENTITY:
        return line_meeting(a, b)
    if a.kind == LINE_ENTITY:
        return _line_circle(a, b.points[0], b.radius)
    if b.kind == LINE_ENTITY:
        return _line_circle(b, a.points[0], a.radius)
    return _circle_circle(a, b)


def crossings(a: Entity, b: Entity) raises -> List[V3]:
    """Return the points where two entities meet.

    Args:
        a: A line, a circle or an arc.
        b: A line, a circle or an arc.

    Returns:
        No point, one point or two. Two entities that lie on each other
        give no point.

    Raises:
        Error: If an entity has another kind, or a line has no length.
    """
    var all = _meet(a, b)
    var out = List[V3]()
    for index in range(len(all)):
        if _on(a, all[index]) and _on(b, all[index]):
            out.append(all[index])
    return out^


def _between(line: Entity, t: Float64) -> V3:
    """Return the point at a place along a line."""
    var a = line.points[0]
    var b = line.points[1]
    return v3(
        a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t
    )


def trim_line(line: Entity, cutter: Entity, pick: V3) raises -> List[Entity]:
    """Return what is left of a line after the picked part is removed.

    Args:
        line: The line.
        cutter: The line, circle or arc that cuts it.
        pick: A point near the part to remove.

    Returns:
        The lines that are left: one, or two when the picked part is
        between two cuts.

    Raises:
        Error: If the cutter does not cut the line between its ends, or
            an entity has a kind that this edit cannot use.
    """
    require_line(line)
    var cuts = crossings(line, cutter)
    var at = along_line(line, pick)
    var low = 0.0
    var high = 1.0
    for index in range(len(cuts)):
        var t = along_line(line, cuts[index])
        if t <= NEAR or t >= 1.0 - NEAR:
            continue
        if t <= at:
            low = max(low, t)
        else:
            high = min(high, t)
    if low == 0.0 and high == 1.0:
        raise Error("The cutting entity does not cut the line")
    var out = List[Entity]()
    if low > 0.0:
        var part = line.copy()
        part.points[1] = _between(line, low)
        out.append(part^)
    if high < 1.0:
        var part = line.copy()
        part.points[0] = _between(line, high)
        out.append(part^)
    return out^


def extend_line(line: Entity, limit: Entity, pick: V3) raises -> Entity:
    """Return a line whose nearer end goes on to another entity.

    Args:
        line: The line.
        limit: The line, circle or arc to reach.
        pick: A point near the end to move.

    Returns:
        The longer line.

    Raises:
        Error: If the line does not reach the limit in that direction,
            or an entity has a kind that this edit cannot use.
    """
    require_line(line)
    var all = _meet(line, limit)
    var at_end = along_line(line, pick) >= 0.5
    var best = -1.0
    for index in range(len(all)):
        var t = along_line(line, all[index])
        var past = t - 1.0 if at_end else -t
        if (
            _on(limit, all[index])
            and past > NEAR
            and (best < 0.0 or past < best)
        ):
            best = past
    if best < 0.0:
        raise Error("The line does not reach the limit")
    var out = line.copy()
    if at_end:
        out.points[1] = _between(line, 1.0 + best)
    else:
        out.points[0] = _between(line, -best)
    return out^
