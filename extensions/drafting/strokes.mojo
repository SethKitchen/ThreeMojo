# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Turn a drawing into straight strokes.

`drawing_strokes` returns one list of segments for a whole drawing. A
line is one stroke. A point is one stroke of no length when
`Drawing.point_mode` is zero. Other modes draw a plus, an X, a tick, a
circle or a square of `Drawing.point_size`. A circle, an arc,
an ellipse and a bulged polyline segment become chords. A polyline with
a width also gets the outline of that width, and fill lines when
`Drawing.fill_mode` is on. An entity with a thickness also gets the
same strokes moved along its extrusion, and a stroke from each end to
that copy. A spline is cut
where it leaves its chord by more than the sagitta. A hatch becomes the
strokes of its loops and of the lines of its pattern. A solid hatch also
gets fill lines. A filled face gets fill lines too. Fill lines are
left out when `Drawing.fill_mode` is off. An invisible edge of a
face is left out unless `Drawing.spl_frame` is on. A polyline whose
line type generation is off starts and ends each segment with a dash.
An insert becomes the
strokes of its block, moved to the insert's place. A block can hold
inserts of other blocks. Text gives no strokes, and neither does a line
without an end. The entities of the paper space are not drawn.

The sagitta sets how many chords an arc gets. It is the largest distance
from a chord to its arc, in the units of the entity's own block. An
insert that scales its block scales this distance too.

A placement moves a point of a block to the drawing. It subtracts the
block's base, scales the three axes, turns about the z axis and adds the
insert's place.
"""

from extensions.drafting.composite import multiline_segments
from extensions.drafting.curves import curve_point, turn_between
from extensions.drafting.drawing import Drawing, Entity, PatternLine, ocs_to_wcs
from extensions.drafting.ids import (
    ARC_ENTITY,
    BLOCK_COLOR,
    BLOCK_LINE,
    BLOCK_WEIGHT,
    CIRCLE_ENTITY,
    DEFAULT_WEIGHT,
    ELLIPSE_ENTITY,
    ENDLESS_ENTITY,
    HATCH_ENTITY,
    INSERT_ENTITY,
    LAYER_COLOR,
    LAYER_LINE,
    LAYER_WEIGHT,
    LINE_ENTITY,
    LayerId,
    LineTypeId,
    POINT_ENTITY,
    POLYLINE_ENTITY,
    RAY_ENTITY,
    SOLID_LINE,
    SPLINE_ENTITY,
)
from extensions.drafting.palette import TRUE_COLOR
from extensions.sdf.vector import V3, distance, lerp, v3
from std.math import acos, atan, atan2, ceil, cos, floor, pi, sin, sqrt
from units.si import Angle64, RADIAN

# The deepest chain of inserts inside inserts that `drawing_strokes` follows.
comptime INSERT_DEPTH = 16

# The most chords that one arc gets, so a very large radius has an end.
comptime CHORD_LIMIT = 100000

# The most dashes, gaps and dots that one entity is cut into. An entity
# that needs more is drawn without gaps.
comptime DASH_LIMIT = 20000

# The most lines, and the most dashes, that one family of a hatch pattern
# gets. A family that needs more is not drawn.
comptime PATTERN_LIMIT = 100000


struct Stroke(Copyable, Movable):
    """One straight segment of a drawing."""

    var a: V3
    """The first end, in drawing units."""
    var b: V3
    """The second end."""
    var layer: LayerId
    """The layer of the entity that gave the stroke."""
    var color: Int
    """The color of the stroke: an index from 1 to 255, or `TRUE_COLOR` of
    the `palette` module plus a true color."""
    var weight: Int
    """The lineweight, in hundredths of a millimeter."""

    def __init__(
        out self,
        a: V3,
        b: V3,
        layer: LayerId,
        color: Int = 7,
        weight: Int = 25,
    ):
        """Create a stroke.

        Args:
            a: The first end.
            b: The second end.
            layer: The layer.
            color: The color.
            weight: The lineweight, in hundredths of a millimeter.
        """
        self.a = a
        self.b = b
        self.layer = layer
        self.color = color
        self.weight = weight


@fieldwise_init
struct Placement(ImplicitlyCopyable):
    """A map from the points of a block to the points of a drawing.

    A point `(x, y, z)` goes to `(xx * x + xy * y + tx, yx * x + yy * y +
    ty, zz * z + tz)`.
    """

    var xx: Float64
    """How far the x of a point moves its x."""
    var xy: Float64
    """How far the y of a point moves its x."""
    var yx: Float64
    """How far the x of a point moves its y."""
    var yy: Float64
    """How far the y of a point moves its y."""
    var zz: Float64
    """The scale of z."""
    var tx: Float64
    """The x of the origin's image."""
    var ty: Float64
    """The y of the origin's image."""
    var tz: Float64
    """The z of the origin's image."""

    def apply(self, p: V3) -> V3:
        """Return the image of a point.

        Args:
            p: The point.

        Returns:
            The point that the placement moves it to.
        """
        return v3(
            self.xx * p.x + self.xy * p.y + self.tx,
            self.yx * p.x + self.yy * p.y + self.ty,
            self.zz * p.z + self.tz,
        )

    def then(self, after: Self) -> Self:
        """Return the placement that applies this one and then another.

        Args:
            after: The placement to apply second.

        Returns:
            The joined placement.
        """
        var origin = after.apply(v3(self.tx, self.ty, self.tz))
        return Self(
            after.xx * self.xx + after.xy * self.yx,
            after.xx * self.xy + after.xy * self.yy,
            after.yx * self.xx + after.yy * self.yx,
            after.yx * self.xy + after.yy * self.yy,
            after.zz * self.zz,
            origin.x,
            origin.y,
            origin.z,
        )


def identity_placement() -> Placement:
    """Return the placement that moves no point.

    Returns:
        The placement.
    """
    return Placement(1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0)


def insert_placement(
    base: V3, at: V3, scale: V3, rotation: Angle64
) -> Placement:
    """Return the placement of an insert.

    Args:
        base: The base point of the block.
        at: The place of the insert.
        scale: The scale of the insert on the three axes of the block.
        rotation: The rotation of the insert about the z axis.

    Returns:
        The placement.
    """
    var angle = rotation.to(RADIAN)
    var c = cos(angle)
    var s = sin(angle)
    var xx = c * scale.x
    var xy = -s * scale.y
    var yx = s * scale.x
    var yy = c * scale.y
    return Placement(
        xx,
        xy,
        yx,
        yy,
        scale.z,
        at.x - xx * base.x - xy * base.y,
        at.y - yx * base.x - yy * base.y,
        at.z - scale.z * base.z,
    )


def chord_count(radius: Float64, sweep: Float64, sagitta: Float64) -> Int:
    """Return how many chords keep an arc inside a sagitta.

    Args:
        radius: The radius of the arc. Above zero.
        sweep: The angle of the arc, in radians. Its sign has no effect.
        sagitta: The largest distance from a chord to the arc. Above zero.

    Returns:
        The count. At least one, and at least three for a full turn. At
        most `CHORD_LIMIT`, also when the sagitta needs more.
    """
    var size = abs(sweep)
    var step = pi
    if sagitta < radius:
        step = 2.0 * acos(1.0 - sagitta / radius)
    if not size <= step * Float64(CHORD_LIMIT):
        return CHORD_LIMIT
    var count = Int(ceil(size / step))
    if size >= 2.0 * pi - 1.0e-12 and count < 3:
        count = 3
    if count < 1:
        count = 1
    return count


def _arc(
    center: V3,
    radius: Float64,
    start: Float64,
    sweep: Float64,
    sagitta: Float64,
    place: Placement,
    layer: LayerId,
    mut out: List[Stroke],
):
    """Append the chords of an arc that turns through `sweep` radians."""
    var count = chord_count(radius, sweep, sagitta)
    var last = place.apply(
        v3(
            center.x + radius * cos(start),
            center.y + radius * sin(start),
            center.z,
        )
    )
    for index in range(1, count + 1):  # pragma: no branch
        var angle = start + sweep * Float64(index) / Float64(count)
        var next = place.apply(
            v3(
                center.x + radius * cos(angle),
                center.y + radius * sin(angle),
                center.z,
            )
        )
        out.append(Stroke(last, next, layer))
        last = next


def _ellipse(
    entity: Entity,
    sagitta: Float64,
    place: Placement,
    mut out: List[Stroke],
):
    """Append the chords of an ellipse.

    The chord count is the count of a circle on the major axis, which
    keeps every chord inside the sagitta.
    """
    var center = entity.points[0]
    var major = entity.points[1]
    var start = entity.start.to(RADIAN)
    var sweep = turn_between(start, entity.end.to(RADIAN))
    var reach = sqrt(major.x * major.x + major.y * major.y)
    var count = chord_count(reach, sweep, sagitta)
    var last = place.apply(center)
    for index in range(count + 1):  # pragma: no branch
        var t = start + sweep * Float64(index) / Float64(count)
        var c = cos(t)
        var s = sin(t) * entity.radius
        var next = place.apply(
            v3(
                center.x + major.x * c - major.y * s,
                center.y + major.y * c + major.x * s,
                center.z,
            )
        )
        if index > 0:
            out.append(Stroke(last, next, entity.layer))
        last = next


def spline_point(entity: Entity, u: Float64) -> V3:
    """Return the point of a spline at a parameter.

    Args:
        entity: The spline.
        u: The parameter. A value outside the range of the curve is
            moved to its nearer end.

    Returns:
        The point, from de Boor's method. A rational spline is worked in
        homogeneous coordinates.
    """
    return curve_point(
        entity.degree, entity.knots, entity.points, entity.weights, u
    )


def _spline_span(
    entity: Entity,
    a: Float64,
    b: Float64,
    sagitta: Float64,
    depth: Int,
    mut out: List[V3],
):
    """Append the points of a spline after `a`, up to and with `b`.

    The span is cut in two when a point at a quarter, a half or three
    quarters of it is farther than the sagitta from the same place on
    its chord. Twelve cuts is the limit.
    """
    var start = spline_point(entity, a)
    var end = spline_point(entity, b)
    var far = False
    for quarter in range(1, 4):
        var t = Float64(quarter) / 4.0
        var on = spline_point(entity, a + (b - a) * t)
        var dx = on.x - (start.x + (end.x - start.x) * t)
        var dy = on.y - (start.y + (end.y - start.y) * t)
        var dz = on.z - (start.z + (end.z - start.z) * t)
        if dx * dx + dy * dy + dz * dz > sagitta * sagitta:
            far = True
    if far and depth < 12:
        var middle = 0.5 * (a + b)
        _spline_span(entity, a, middle, sagitta, depth + 1, out)
        _spline_span(entity, middle, b, sagitta, depth + 1, out)
    else:
        out.append(end)


def _spline(
    entity: Entity, sagitta: Float64, place: Placement, mut out: List[Stroke]
):
    """Append the strokes of a spline, one knot span after another."""
    var p = entity.degree
    var n = len(entity.points)
    var points = List[V3]()
    points.append(spline_point(entity, entity.knots[p]))
    for k in range(p, n):  # pragma: no branch
        if entity.knots[k + 1] > entity.knots[k]:
            _spline_span(
                entity, entity.knots[k], entity.knots[k + 1], sagitta, 0, points
            )
    for index in range(1, len(points)):
        out.append(
            Stroke(
                place.apply(points[index - 1]),
                place.apply(points[index]),
                entity.layer,
            )
        )


def _hidden_edge(drawing: Drawing, entity: Entity, vertex: Int) -> Bool:
    """Return whether a face edge is left out of the strokes."""
    return entity.hidden & (1 << vertex) != 0 and not drawing.spl_frame


def _wide(entity: Entity) -> Bool:
    """Return whether a polyline has a segment with a width."""
    for index in range(len(entity.start_widths)):
        if entity.start_widths[index] > 0.0:
            return True
    for index in range(len(entity.end_widths)):
        if entity.end_widths[index] > 0.0:
            return True
    return False


def _width_at(entity: Entity, vertex: Int, start: Bool) -> Float64:
    """Return the start or the end width of one segment."""
    if start:
        if vertex < len(entity.start_widths):
            return max(entity.start_widths[vertex], 0.0)
        return 0.0
    if vertex < len(entity.end_widths):
        return max(entity.end_widths[vertex], 0.0)
    return 0.0


def _band(
    a: V3,
    b: V3,
    start_width: Float64,
    end_width: Float64,
    layer: LayerId,
    mut walls: List[Stroke],
    mut fill: List[Stroke],
    filled: Bool,
    sagitta: Float64,
):
    """Append the outline of one wide segment, and its fill when asked."""
    var dx = b.x - a.x
    var dy = b.y - a.y
    var reach = sqrt(dx * dx + dy * dy)
    if reach == 0.0:
        return
    var nx = -dy / reach
    var ny = dx / reach
    var left_a = v3(
        a.x + nx * start_width / 2.0, a.y + ny * start_width / 2.0, a.z
    )
    var right_a = v3(
        a.x - nx * start_width / 2.0, a.y - ny * start_width / 2.0, a.z
    )
    var left_b = v3(b.x + nx * end_width / 2.0, b.y + ny * end_width / 2.0, b.z)
    var right_b = v3(
        b.x - nx * end_width / 2.0, b.y - ny * end_width / 2.0, b.z
    )
    walls.append(Stroke(left_a, left_b, layer))
    walls.append(Stroke(right_a, right_b, layer))
    walls.append(Stroke(left_a, right_a, layer))
    walls.append(Stroke(left_b, right_b, layer))
    if filled:
        var loop = List[Stroke]()
        loop.append(Stroke(left_a, left_b, layer))
        loop.append(Stroke(left_b, right_b, layer))
        loop.append(Stroke(right_b, right_a, layer))
        loop.append(Stroke(right_a, left_a, layer))
        var none = List[Float64]()
        fill.extend(
            pattern_strokes(
                PatternLine(
                    Angle64(0.0, RADIAN),
                    v3(0.0, 0.0, 0.0),
                    v3(0.0, sagitta, 0.0),
                    none^,
                ),
                loop,
                a.z,
            )
        )


def _wide_segment(
    entity: Entity,
    vertex: Int,
    next: Int,
    sagitta: Float64,
    layer: LayerId,
    mut walls: List[Stroke],
    mut fill: List[Stroke],
    filled: Bool,
):
    """Append the outline of one wide polyline segment."""
    var a = entity.points[vertex]
    var b = entity.points[next]
    var start_width = _width_at(entity, vertex, True)
    var end_width = _width_at(entity, vertex, False)
    var bulge = entity.bulges[vertex] if vertex < len(entity.bulges) else 0.0
    var dx = b.x - a.x
    var dy = b.y - a.y
    var chord = sqrt(dx * dx + dy * dy)
    if bulge == 0.0 or chord == 0.0:
        _band(
            a,
            b,
            start_width,
            end_width,
            layer,
            walls,
            fill,
            filled,
            sagitta,
        )
        return
    var sweep = 4.0 * atan(bulge)
    var offset = (1.0 - bulge * bulge) / (4.0 * bulge)
    var center = v3(
        0.5 * (a.x + b.x) - dy * offset, 0.5 * (a.y + b.y) + dx * offset, a.z
    )
    var radius = chord * (1.0 + bulge * bulge) / (4.0 * abs(bulge))
    var start = atan2(a.y - center.y, a.x - center.x)
    var count = chord_count(radius, sweep, sagitta)
    var last = a
    for index in range(1, count + 1):  # pragma: no branch
        var angle = start + sweep * Float64(index) / Float64(count)
        var next_point = v3(
            center.x + radius * cos(angle),
            center.y + radius * sin(angle),
            a.z,
        )
        var t0 = Float64(index - 1) / Float64(count)
        var t1 = Float64(index) / Float64(count)
        _band(
            last,
            next_point,
            start_width + (end_width - start_width) * t0,
            start_width + (end_width - start_width) * t1,
            layer,
            walls,
            fill,
            filled,
            sagitta,
        )
        last = next_point


def _segment(
    a: V3,
    b: V3,
    bulge: Float64,
    sagitta: Float64,
    place: Placement,
    layer: LayerId,
    mut out: List[Stroke],
):
    """Append one polyline segment: a line, or the chords of its arc."""
    var dx = b.x - a.x
    var dy = b.y - a.y
    var chord = sqrt(dx * dx + dy * dy)
    if bulge == 0.0 or chord == 0.0:
        out.append(Stroke(place.apply(a), place.apply(b), layer))
        return
    var sweep = 4.0 * atan(bulge)
    var offset = (1.0 - bulge * bulge) / (4.0 * bulge)
    var center = v3(
        0.5 * (a.x + b.x) - dy * offset, 0.5 * (a.y + b.y) + dx * offset, a.z
    )
    var radius = chord * (1.0 + bulge * bulge) / (4.0 * abs(bulge))
    var start = atan2(a.y - center.y, a.x - center.x)
    _arc(center, radius, start, sweep, sagitta, place, layer, out)


def _sort(mut values: List[Float64]):
    """Put a short list of numbers in rising order."""
    for index in range(1, len(values)):
        var value = values[index]
        var at = index
        while at > 0 and values[at - 1] > value:
            values[at] = values[at - 1]
            at -= 1
        values[at] = value


def _dashes_between(
    line: PatternLine, low: Float64, high: Float64, mut out: List[Float64]
):
    """Append the ends of the dashes of a pattern line in a range."""
    var size = 0.0
    for index in range(len(line.dashes)):
        size += abs(line.dashes[index])
    if not size > 0.0:
        out.append(low)
        out.append(high)
        return
    var at = floor(low / size) * size
    while at < high:
        for index in range(len(line.dashes)):  # pragma: no branch
            var end = at + abs(line.dashes[index])
            if line.dashes[index] >= 0.0 and end >= low and at <= high:
                out.append(max(at, low))
                out.append(min(end, high))
            at = end


def _inside_loop(entity: Entity, loop: Int, point: V3) -> Bool:
    """Return whether a point is inside one loop of a hatch."""
    var start = 0
    for index in range(loop):
        start += entity.loops[index]
    var size = entity.loops[loop]
    var inside = False
    for vertex in range(size):  # pragma: no branch
        var a = entity.points[start + vertex]
        var b = entity.points[start + (vertex + 1) % size]
        if (a.y > point.y) == (b.y > point.y):
            continue
        var x = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
        if point.x < x:
            inside = not inside
    return inside


def _keep_loop(entity: Entity, loop: Int) -> Bool:
    """Return whether a hatch style uses this loop as a border."""
    if entity.hatch_style == 0:
        return True
    var depth = 0
    var start = 0
    for index in range(loop):
        start += entity.loops[index]
    var sample = entity.points[start]
    for other in range(len(entity.loops)):  # pragma: no branch
        if other != loop and _inside_loop(entity, other, sample):
            depth += 1
    if entity.hatch_style == 2:
        return depth == 0
    return depth <= 1


def pattern_strokes(
    line: PatternLine, border: List[Stroke], z: Float64
) -> List[Stroke]:
    """Return the dashes of one family of pattern lines inside a border.

    Args:
        line: The family.
        border: The strokes of closed loops. A place is inside when a
            line from it crosses the border an odd number of times, so a
            loop inside a loop is a hole.
        z: The z of the strokes.

    Returns:
        The strokes, with the layer of the border. None when the step has
        no part across the lines, or the family needs more than
        `PATTERN_LIMIT` lines or dashes.
    """
    var out = List[Stroke]()
    var ux = cos(line.angle.to(RADIAN))
    var uy = sin(line.angle.to(RADIAN))
    var across = line.step.y * ux - line.step.x * uy
    var along = line.step.x * ux + line.step.y * uy
    # The place of each end of the border along and across the lines.
    var places = List[Float64]()
    var low = 0.0
    var high = 0.0
    for index in range(len(border)):
        for end in range(2):
            var p = border[index].a if end == 0 else border[index].b
            var dx = p.x - line.base.x
            var dy = p.y - line.base.y
            var v = dy * ux - dx * uy
            low = v if index == 0 and end == 0 else min(low, v)
            high = v if index == 0 and end == 0 else max(high, v)
            places.append(dx * ux + dy * uy)
            places.append(v)
    var reach = max(abs(low), abs(high))
    if abs(across) <= 1.0e-12 * reach or len(border) == 0:
        return out^
    if not (high - low) / abs(across) <= Float64(PATTERN_LIMIT):
        return out^
    var first = Int(ceil(min(low / across, high / across)))
    var last = Int(floor(max(low / across, high / across)))
    # The border strokes that each line crosses.
    var cuts = List[List[Float64]]()
    for _ in range(first, last + 1):  # pragma: no branch
        cuts.append(List[Float64]())
    for index in range(len(border)):  # pragma: no branch
        var sa = places[4 * index]
        var va = places[4 * index + 1]
        var sb = places[4 * index + 2]
        var vb = places[4 * index + 3]
        if va == vb:
            continue
        var from_line = Int(ceil(min(va / across, vb / across)))
        var to_line = Int(floor(max(va / across, vb / across)))
        for k in range(max(from_line, first), min(to_line, last) + 1):
            var level = Float64(k) * across
            # One end of a stroke counts and the other does not.
            if (va > level) == (vb > level):
                continue
            var t = (level - va) / (vb - va)
            cuts[k - first].append(sa + (sb - sa) * t)
    # Count the dashes before any is made.
    var size = 0.0
    for index in range(len(line.dashes)):
        size += abs(line.dashes[index])
    var inside = 0.0
    for row in range(len(cuts)):  # pragma: no branch
        _sort(cuts[row])
        for pair in range(len(cuts[row]) // 2):
            inside += cuts[row][2 * pair + 1] - cuts[row][2 * pair]
    if size > 0.0 and inside / size * Float64(len(line.dashes)) > Float64(
        PATTERN_LIMIT
    ):
        return out^
    for row in range(len(cuts)):  # pragma: no branch
        var shift = Float64(first + row) * along
        var x = line.base.x + Float64(first + row) * line.step.x
        var y = line.base.y + Float64(first + row) * line.step.y
        for pair in range(len(cuts[row]) // 2):
            var ends = List[Float64]()
            _dashes_between(
                line,
                cuts[row][2 * pair] - shift,
                cuts[row][2 * pair + 1] - shift,
                ends,
            )
            for k in range(len(ends) // 2):
                var a = ends[2 * k]
                var b = ends[2 * k + 1]
                out.append(
                    Stroke(
                        v3(x + a * ux, y + a * uy, z),
                        v3(x + b * ux, y + b * uy, z),
                        border[0].layer,
                    )
                )
    return out^


def grid_moves(insert: Entity) -> List[Placement]:
    """Return the moves of the copies that an insert places.

    Args:
        insert: The insert.

    Returns:
        One placement for each copy, one row after another. The first
        moves nothing. The columns go along the x axis of the insert and
        the rows along its y axis. The scale of the insert does not
        change the distance between them.
    """
    var c = cos(insert.start.to(RADIAN))
    var s = sin(insert.start.to(RADIAN))
    var out = List[Placement]()
    for row in range(insert.rows):
        for column in range(insert.columns):
            var x = Float64(column) * insert.column_step
            var y = Float64(row) * insert.row_step
            var move = identity_placement()
            move.tx = c * x - s * y
            move.ty = s * x + c * y
            out.append(move)
    return out^


def is_hidden(drawing: Drawing, entity: Entity) -> Bool:
    """Return whether the layer or the reference hides an entity.

    Args:
        drawing: The drawing that holds the entity.
        entity: The entity.

    Returns:
        Whether the layer is frozen, or is off and the entity is not an
        insert. The entities of a placed block have layers of their own.
    """
    if entity.attachment:
        ref frame = entity.attachment.value()
        if frame.record == "IMAGE" and frame.flags & 1 == 0:
            return True
        if not frame.raster() and frame.flags & 2 == 0:
            return True
    ref layer = drawing.layers[entity.layer.value]
    return layer.frozen or (layer.off and entity.kind != INSERT_ENTITY)


def drawn_color(drawing: Drawing, entity: Entity, block_color: Int) -> Int:
    """Return the color that an entity is drawn with.

    Args:
        drawing: The drawing that holds the entity.
        entity: The entity.
        block_color: The color of the insert that places the
            entity's block. Seven outside a block.

    Returns:
        The color of the entity, of its layer or of the insert: an index,
        or `TRUE_COLOR` plus a true color.
    """
    if entity.rgb >= 0:
        return TRUE_COLOR + entity.rgb
    if entity.color == LAYER_COLOR:
        ref layer = drawing.layers[entity.layer.value]
        return layer.color if layer.rgb < 0 else TRUE_COLOR + layer.rgb
    if entity.color == BLOCK_COLOR:
        return block_color
    return entity.color


def drawn_weight(drawing: Drawing, entity: Entity, block_weight: Int) -> Int:
    """Return the lineweight that an entity is drawn with.

    Args:
        drawing: The drawing that holds the entity.
        entity: The entity.
        block_weight: The lineweight of the insert that places the
            entity's block, in hundredths of a millimeter.

    Returns:
        Hundredths of a millimeter. `DEFAULT_WEIGHT` becomes the default
        lineweight of the drawing.
    """
    var weight = entity.line_weight
    if weight == LAYER_WEIGHT:
        weight = drawing.layers[entity.layer.value].line_weight
    elif weight == BLOCK_WEIGHT:
        weight = block_weight
    if weight == DEFAULT_WEIGHT or weight == LAYER_WEIGHT:
        weight = drawing.line_weight
    if weight == DEFAULT_WEIGHT or weight < 0:
        return 25
    return weight


@fieldwise_init
struct AttachmentInstance(Copyable, Movable):
    """One visible attachment with its insert path and resolved style."""

    var entity: Entity
    """The source in the coordinate system of the containing block."""
    var color: Int
    """The color after layer and block inheritance."""
    var weight: Int
    """The lineweight after layer and block inheritance."""
    var _steps: List[Tuple[Placement, V3]]

    def apply(self, point: V3) -> V3:
        """Map a point from the containing block into the selected space."""
        var p = point
        for i in range(len(self._steps) - 1, -1, -1):
            ref step = self._steps[i]
            p = ocs_to_wcs(step[0].apply(p), step[1])
        return p


def _attachments(
    drawing: Drawing,
    entities: List[Entity],
    raster: Bool,
    block_color: Int,
    block_weight: Int,
    mut steps: List[Tuple[Placement, V3]],
    mut out: List[AttachmentInstance],
) raises:
    """Follow insert instances, including grids and tilted block planes."""
    for i in range(len(entities)):
        ref entity = entities[i]
        if not entity.attachment and entity.kind != INSERT_ENTITY:
            continue
        if is_hidden(drawing, entity):
            continue
        var color = drawn_color(drawing, entity, block_color)
        var weight = drawn_weight(drawing, entity, block_weight)
        if entity.attachment:
            ref frame = entity.attachment.value()
            if (
                entity.text != ""
                and frame.raster() == raster
                and frame.record != "WIPEOUT"
            ):
                out.append(
                    AttachmentInstance(
                        entity.copy(), color, weight, steps.copy()
                    )
                )
            continue
        if len(steps) >= INSERT_DEPTH:
            raise Error("The inserts of a drawing are nested too deep")
        ref block = drawing.blocks[entity.block.value]
        var inner = insert_placement(
            block.base, entity.points[0], entity.scale, entity.start
        )
        var moves = grid_moves(entity)
        for k in range(len(moves)):  # pragma: no branch
            steps.append((inner.then(moves[k]), entity.extrusion))
            _attachments(
                drawing, block.entities, raster, color, weight, steps, out
            )
            _ = steps.pop()


def attachment_instances(
    drawing: Drawing,
    raster: Bool,
    paper: Bool = False,
) raises -> List[AttachmentInstance]:
    """Return visible references in drawing order.

    Args:
        drawing: The drawing with block definitions and inserts.
        raster: True for images, False for underlays.
        paper: Select the active paper space instead of the model.

    Returns:
        One instance for each placed copy of a reference.

    Raises:
        Error: If insert nesting exceeds `INSERT_DEPTH`.
    """
    var out = List[AttachmentInstance]()
    var steps = List[Tuple[Placement, V3]]()
    if paper:
        _attachments(
            drawing, drawing.paper, raster, 7, drawing.line_weight, steps, out
        )
    else:
        _attachments(
            drawing,
            drawing.entities,
            raster,
            7,
            drawing.line_weight,
            steps,
            out,
        )
    return out^


def dashed_strokes(
    strokes: List[Stroke], pattern: List[Float64], scale: Float64
) -> List[Stroke]:
    """Return the dashes and dots of a chain of strokes.

    The pattern starts at the start of the first stroke and goes on from
    one stroke to the next.

    Args:
        strokes: The strokes of one entity, in order.
        pattern: The parts: above zero a dash, below zero a gap, and zero
            a dot.
        scale: The scale of the pattern. Above zero.

    Returns:
        The strokes of the dashes. A dot is a stroke of no length. The
        strokes come back unchanged when the pattern has no gap, or when
        it would cut them into more than `DASH_LIMIT` parts.
    """
    var size = 0.0
    var gaps = 0
    for index in range(len(pattern)):
        size += abs(pattern[index]) * scale
        if pattern[index] < 0.0:
            gaps += 1
    var total = 0.0
    for index in range(len(strokes)):
        total += distance(strokes[index].a, strokes[index].b)
    if (
        gaps == 0
        or not size > 0.0
        or total / size * Float64(len(pattern)) > Float64(DASH_LIMIT)
    ):
        return strokes.copy()
    var out = List[Stroke]()
    var part = 0
    var left = abs(pattern[0]) * scale
    for index in range(len(strokes)):
        ref stroke = strokes[index]
        var reach = distance(stroke.a, stroke.b)
        var at = 0.0
        while at < reach:
            var step = min(left, reach - at)
            if pattern[part] >= 0.0:
                var dash = stroke.copy()
                dash.a = lerp(stroke.a, stroke.b, at / reach)
                dash.b = lerp(stroke.a, stroke.b, (at + step) / reach)
                out.append(dash^)
            at += step
            left -= step
            if left <= 1.0e-12 * size:
                part = (part + 1) % len(pattern)
                left = abs(pattern[part]) * scale
    return out^


def _chain_length(strokes: List[Stroke]) -> Float64:
    """Return the length of a chain of strokes."""
    var total = 0.0
    for index in range(len(strokes)):  # pragma: no branch
        total += distance(strokes[index].a, strokes[index].b)
    return total


def _fit_scale(
    strokes: List[Stroke], pattern: List[Float64], scale: Float64
) -> Float64:
    """Return a scale that starts and ends a segment with a dash."""
    if not pattern[0] > 0.0:
        return scale
    var length = _chain_length(strokes)
    var plen = 0.0
    for index in range(len(pattern)):  # pragma: no branch
        plen += abs(pattern[index])
    plen *= scale
    var first = pattern[0] * scale
    if not length > 0.0:
        return scale
    if length <= first:
        return scale * length / first
    var n = Int(floor((length - first) / plen))
    var fitted = Float64(n) * plen + first
    return scale * length / fitted


def _dash_segments(
    strokes: List[Stroke],
    cuts: List[Int],
    before: Int,
    pattern: List[Float64],
    scale: Float64,
) -> List[Stroke]:
    """Return the dashes of each polyline segment."""
    var out = List[Stroke]()
    var start = before
    for index in range(len(cuts)):  # pragma: no branch
        var piece = List[Stroke]()
        for stroke in range(start, cuts[index]):  # pragma: no branch
            piece.append(strokes[stroke].copy())
        out.extend(
            dashed_strokes(piece, pattern, _fit_scale(piece, pattern, scale))
        )
        start = cuts[index]
    return out^


def _point_mark(
    at: V3,
    mode: Int,
    size: Float64,
    sagitta: Float64,
    layer: LayerId,
    mut out: List[Stroke],
):
    """Append the strokes of one point.

    Mode zero is a stroke of no length. Mode one draws nothing. Mode two
    is a plus, mode three is an X, and mode four is a tick. Adding 32
    draws a circle, adding 64 draws a square, and adding 96 draws both.
    """
    var figure = mode % 32
    var ring = (mode // 32) % 2 == 1
    var box = (mode // 64) % 2 == 1
    if figure == 1 and not ring and not box:
        return
    if figure == 0 and not ring and not box:
        out.append(Stroke(at, at, layer))
        return
    var reach = size
    if reach < 0.0:
        reach = -reach
    if not reach > 0.0:
        reach = 1.0
    var half = reach / 2.0
    if figure == 0:
        out.append(Stroke(at, at, layer))
    elif figure == 2:
        out.append(
            Stroke(
                v3(at.x - half, at.y, at.z), v3(at.x + half, at.y, at.z), layer
            )
        )
        out.append(
            Stroke(
                v3(at.x, at.y - half, at.z), v3(at.x, at.y + half, at.z), layer
            )
        )
    elif figure == 3:
        out.append(
            Stroke(
                v3(at.x - half, at.y - half, at.z),
                v3(at.x + half, at.y + half, at.z),
                layer,
            )
        )
        out.append(
            Stroke(
                v3(at.x - half, at.y + half, at.z),
                v3(at.x + half, at.y - half, at.z),
                layer,
            )
        )
    elif figure == 4:
        out.append(Stroke(at, v3(at.x, at.y + half, at.z), layer))
    elif not ring and not box:
        out.append(Stroke(at, at, layer))
    var flat = identity_placement()
    if ring:
        _arc(at, half, 0.0, 2.0 * pi, sagitta, flat, layer, out)
    if box:
        out.append(
            Stroke(
                v3(at.x - half, at.y - half, at.z),
                v3(at.x + half, at.y - half, at.z),
                layer,
            )
        )
        out.append(
            Stroke(
                v3(at.x + half, at.y - half, at.z),
                v3(at.x + half, at.y + half, at.z),
                layer,
            )
        )
        out.append(
            Stroke(
                v3(at.x + half, at.y + half, at.z),
                v3(at.x - half, at.y + half, at.z),
                layer,
            )
        )
        out.append(
            Stroke(
                v3(at.x - half, at.y + half, at.z),
                v3(at.x - half, at.y - half, at.z),
                layer,
            )
        )


def _entities(
    drawing: Drawing,
    entities: List[Entity],
    sagitta: Float64,
    place: Placement,
    block_color: Int,
    block_line: LineTypeId,
    block_weight: Int,
    depth: Int,
    mut out: List[Stroke],
    cut: Bool = True,
) raises:
    """Append the strokes of a list of entities under a placement."""
    for index in range(len(entities)):
        ref entity = entities[index]
        var layer = entity.layer
        if is_hidden(drawing, entity):
            continue
        var before = len(out)
        var cuts = List[Int]()
        var color = drawn_color(drawing, entity, block_color)
        var weight = drawn_weight(drawing, entity, block_weight)
        var line = entity.line_type
        if line == LAYER_LINE:
            line = drawing.layers[layer.value].line_type
        elif line == BLOCK_LINE:
            line = block_line
        var flat = identity_placement()
        if entity.kind == POINT_ENTITY:
            _point_mark(
                entity.points[0],
                drawing.point_mode,
                drawing.point_size,
                sagitta,
                layer,
                out,
            )
        elif entity.kind == LINE_ENTITY:
            out.append(Stroke(entity.points[0], entity.points[1], layer))
        elif entity.kind == CIRCLE_ENTITY:
            _arc(
                entity.points[0],
                entity.radius,
                0.0,
                2.0 * pi,
                sagitta,
                flat,
                layer,
                out,
            )
        elif entity.kind == ARC_ENTITY:
            var start = entity.start.to(RADIAN)
            var sweep = turn_between(start, entity.end.to(RADIAN))
            _arc(
                entity.points[0],
                entity.radius,
                start,
                sweep,
                sagitta,
                flat,
                layer,
                out,
            )
        elif entity.kind == ELLIPSE_ENTITY:
            _ellipse(entity, sagitta, flat, out)
        elif entity.kind == SPLINE_ENTITY:
            _spline(entity, sagitta, flat, out)
        elif entity.kind == POLYLINE_ENTITY and len(entity.line_cuts) > 0:
            var pieces = multiline_segments(entity)
            for i in range(len(pieces)):  # pragma: no branch
                out.append(Stroke(pieces[i][0], pieces[i][1], layer))
                cuts.append(len(out) - before)
        elif entity.kind == POLYLINE_ENTITY:
            var count = len(entity.points)
            for vertex in range(count - 1):
                if _hidden_edge(drawing, entity, vertex):
                    continue
                _segment(
                    entity.points[vertex],
                    entity.points[vertex + 1],
                    entity.bulges[vertex],
                    sagitta,
                    flat,
                    layer,
                    out,
                )
                cuts.append(len(out) - before)
            if entity.closed and count > 1:
                if not _hidden_edge(drawing, entity, count - 1):
                    _segment(
                        entity.points[count - 1],
                        entity.points[0],
                        entity.bulges[count - 1],
                        sagitta,
                        flat,
                        layer,
                        out,
                    )
                    cuts.append(len(out) - before)
            if _wide(entity) and count > 1:
                var walls = List[Stroke]()
                var fill = List[Stroke]()
                for vertex in range(count - 1):  # pragma: no branch
                    if _hidden_edge(drawing, entity, vertex):
                        continue
                    _wide_segment(
                        entity,
                        vertex,
                        vertex + 1,
                        sagitta,
                        layer,
                        walls,
                        fill,
                        drawing.fill_mode,
                    )
                if entity.closed:
                    if not _hidden_edge(drawing, entity, count - 1):
                        _wide_segment(
                            entity,
                            count - 1,
                            0,
                            sagitta,
                            layer,
                            walls,
                            fill,
                            drawing.fill_mode,
                        )
                for part in range(len(walls)):
                    out.append(Stroke(walls[part].a, walls[part].b, layer))
                for part in range(len(fill)):
                    out.append(Stroke(fill[part].a, fill[part].b, layer))
            if (
                drawing.fill_mode
                and entity.filled
                and entity.closed
                and count > 1
            ):
                var walls = List[Stroke]()
                for vertex in range(count - 1):  # pragma: no branch
                    _segment(
                        entity.points[vertex],
                        entity.points[vertex + 1],
                        entity.bulges[vertex],
                        sagitta,
                        flat,
                        layer,
                        walls,
                    )
                _segment(
                    entity.points[count - 1],
                    entity.points[0],
                    entity.bulges[count - 1],
                    sagitta,
                    flat,
                    layer,
                    walls,
                )
                var none = List[Float64]()
                var fill = pattern_strokes(
                    PatternLine(
                        Angle64(0.0, RADIAN),
                        v3(0.0, 0.0, 0.0),
                        v3(0.0, sagitta, 0.0),
                        none^,
                    ),
                    walls,
                    entity.points[0].z,
                )
                for part in range(len(fill)):
                    out.append(Stroke(fill[part].a, fill[part].b, layer))
        elif entity.kind == HATCH_ENTITY:
            var first = 0
            var border = List[Stroke]()
            for loop in range(len(entity.loops)):  # pragma: no branch
                var size = entity.loops[loop]
                for vertex in range(size):  # pragma: no branch
                    _segment(
                        entity.points[first + vertex],
                        entity.points[first + (vertex + 1) % size],
                        entity.bulges[first + vertex],
                        sagitta,
                        flat,
                        layer,
                        border,
                    )
                first += size
            var fill = border.copy()
            var walls = List[Stroke]()
            var first_wall = 0
            for loop in range(len(entity.loops)):  # pragma: no branch
                var size = entity.loops[loop]
                if _keep_loop(entity, loop):
                    for vertex in range(size):  # pragma: no branch
                        _segment(
                            entity.points[first_wall + vertex],
                            entity.points[first_wall + (vertex + 1) % size],
                            entity.bulges[first_wall + vertex],
                            sagitta,
                            flat,
                            layer,
                            walls,
                        )
                first_wall += size
            for line in range(len(entity.pattern)):
                fill.extend(
                    pattern_strokes(
                        entity.pattern[line], walls, entity.points[0].z
                    )
                )
            if drawing.fill_mode and entity.closed:
                var none = List[Float64]()
                fill.extend(
                    pattern_strokes(
                        PatternLine(
                            Angle64(0.0, RADIAN),
                            v3(0.0, 0.0, 0.0),
                            v3(0.0, sagitta, 0.0),
                            none^,
                        ),
                        walls,
                        entity.points[0].z,
                    )
                )
            for part in range(len(fill)):  # pragma: no branch
                out.append(Stroke(fill[part].a, fill[part].b, layer))
        elif entity.kind == INSERT_ENTITY:
            if depth >= INSERT_DEPTH:
                raise Error("The inserts of a drawing are nested too deep")
            ref block = drawing.blocks[entity.block.value]
            var inner = insert_placement(
                block.base, entity.points[0], entity.scale, entity.start
            )
            var moves = grid_moves(entity)
            var tilted = (
                entity.extrusion.x != 0.0
                or entity.extrusion.y != 0.0
                or entity.extrusion.z != 1.0
            )
            var start_all = len(out)
            for copy in range(len(moves)):  # pragma: no branch
                var local = inner.then(moves[copy])
                var child = local if tilted else local.then(place)
                var start_at = len(out)
                _entities(
                    drawing,
                    block.entities,
                    sagitta,
                    child,
                    color,
                    line,
                    weight,
                    depth + 1,
                    out,
                    cut,
                )
                if tilted:
                    for stroke in range(start_at, len(out)):
                        out[stroke].a = place.apply(
                            ocs_to_wcs(out[stroke].a, entity.extrusion)
                        )
                        out[stroke].b = place.apply(
                            ocs_to_wcs(out[stroke].b, entity.extrusion)
                        )
            _extrude(out, start_all, entity)
            continue
        var world = (
            entity.kind == LINE_ENTITY
            or entity.kind == POINT_ENTITY
            or entity.kind == RAY_ENTITY
            or entity.kind == ENDLESS_ENTITY
        )
        for stroke in range(before, len(out)):
            if world:
                out[stroke].a = place.apply(out[stroke].a)
                out[stroke].b = place.apply(out[stroke].b)
            else:
                out[stroke].a = place.apply(
                    ocs_to_wcs(out[stroke].a, entity.extrusion)
                )
                out[stroke].b = place.apply(
                    ocs_to_wcs(out[stroke].b, entity.extrusion)
                )
            out[stroke].color = color
            out[stroke].weight = weight
        ref pattern = drawing.line_types[line.value].pattern
        if (
            cut
            and len(pattern) > 0
            and entity.kind != POINT_ENTITY
            and entity.kind != HATCH_ENTITY
            and not entity.filled
        ):
            var chain = List[Stroke](out[before:])
            out.shrink(before)
            var scale = drawing.line_scale * entity.line_scale
            if (
                entity.kind == POLYLINE_ENTITY
                and not entity.pline_gen
                and len(cuts) > 0
            ):
                out.extend(_dash_segments(chain, cuts, 0, pattern, scale))
            else:
                out.extend(dashed_strokes(chain, pattern, scale))
        if cut:
            _extrude(out, before, entity)


def _rise(point: V3, along: V3) -> V3:
    """Return a point moved by a vector."""
    return v3(point.x + along.x, point.y + along.y, point.z + along.z)


def _extrude(mut out: List[Stroke], before: Int, entity: Entity):
    """Add the strokes of an entity moved by its thickness."""
    if entity.thickness == 0.0 or before >= len(out):
        return
    var axis = entity.extrusion
    var size = sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
    if size == 0.0:
        axis = v3(0.0, 0.0, 1.0)
        size = 1.0
    var along = v3(
        entity.thickness * axis.x / size,
        entity.thickness * axis.y / size,
        entity.thickness * axis.z / size,
    )
    var count = len(out)
    for index in range(before, count):  # pragma: no branch
        var a = out[index].a
        var b = out[index].b
        var layer = out[index].layer
        var color = out[index].color
        var weight = out[index].weight
        var top = Stroke(_rise(a, along), _rise(b, along), layer, color, weight)
        out.append(top^)
        var rise_a = Stroke(a, _rise(a, along), layer, color, weight)
        out.append(rise_a^)
        if a.x != b.x or a.y != b.y or a.z != b.z:
            var rise_b = Stroke(b, _rise(b, along), layer, color, weight)
            out.append(rise_b^)


def drawing_strokes(drawing: Drawing, sagitta: Float64) raises -> List[Stroke]:
    """Return the strokes of a drawing.

    Args:
        drawing: The drawing.
        sagitta: The largest distance from a chord to its arc, in the
            units of the entity's own block.

    Returns:
        The strokes, in the order of the entities.

    Raises:
        Error: If the sagitta is not above zero, or inserts are nested
            more than `INSERT_DEPTH` deep. A block that inserts itself is
            nested without end.
    """
    return entity_strokes(drawing, drawing.entities, sagitta)


def entity_strokes(
    drawing: Drawing, entities: List[Entity], sagitta: Float64
) raises -> List[Stroke]:
    """Return the strokes of a list of entities of a drawing.

    Args:
        drawing: The drawing that holds the layers and the blocks.
        entities: The entities, such as those of a sheet.
        sagitta: As in `drawing_strokes`.

    Returns:
        The strokes, in the order of the entities. An entity on a layer
        that is off or frozen gives none.

    Raises:
        Error: As in `drawing_strokes`.
    """
    if not sagitta > 0.0:
        raise Error("A sagitta must be above zero")
    var out = List[Stroke]()
    _entities(
        drawing,
        entities,
        sagitta,
        identity_placement(),
        7,
        SOLID_LINE,
        drawing.line_weight,
        0,
        out,
    )
    return out^


def entity_chain(
    drawing: Drawing,
    entities: List[Entity],
    sagitta: Float64,
    place: Placement = identity_placement(),
) raises -> List[Stroke]:
    """Return the strokes of entities before a line type cuts them.

    Args:
        drawing: The drawing that holds the layers and the blocks.
        entities: The entities.
        sagitta: As in `drawing_strokes`.
        place: The placement to apply to the strokes.

    Returns:
        The strokes, with no dashes.

    Raises:
        Error: As in `drawing_strokes`.
    """
    if not sagitta > 0.0:
        raise Error("A sagitta must be above zero")
    var out = List[Stroke]()
    _entities(
        drawing,
        entities,
        sagitta,
        place,
        7,
        SOLID_LINE,
        drawing.line_weight,
        0,
        out,
        False,
    )
    return out^
