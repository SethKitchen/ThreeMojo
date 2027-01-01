# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Fills and strokes of SVG outlines, from three.js's
`ShapePath.toShapes`, `SVGLoader.getStrokeStyle` and
`SVGLoader.pointsToStroke` (r188).

**Fills.** `create_shapes` sorts the outlines of an `SvgShapePath` into
shapes with holes, by the path's `fill-rule`. It takes the largest outline
first, finds the innermost outline around each one, and adds the turns of
the outlines around a point: one for each that runs counterclockwise, less
one for each that runs clockwise. With `nonzero`, the default, a point is
filled when that sum is not zero. With `evenodd`, a point is filled when
the sum is odd. An outline with the fill on both sides of it is left out.

**Strokes.** `points_to_stroke` turns a list of points into triangles
around them, as wide as the style's `stroke-width`: straight segments,
joins where the points turn (`miter`, `miter-clip`, `round` or
`bevel`), and caps at the ends of an open line (`butt`, `round` or
`square`). A closed list, with its last point equal to its first, has no
caps. `u` runs along the line and `v` across it, as in three.js.

**Where this port differs.** three.js warns of a fill rule that is not
known and reads it as `nonzero`. This refuses one. three.js returns `null` for a stroke with no
triangles. Here the stroke has a `count` of zero, and
`SvgStroke.to_geometry` refuses it.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from math.rounded_product import rounded_product
from math.norm import (
    _ordinary_squared,
    length2,
    normalized2,
    normalized_difference2,
)
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import NORMAL, POSITION, UV, BufferGeometry
from loaders.svg_path import (
    JS_EPSILON,
    SvgShapePath,
    SvgStyle,
    SvgSubPath,
    SvgVector,
    same_point,
)
from math.path import Shape
from std.math import fma, acos, cos, isfinite, max, min, pi, sin, sqrt
from core.ordinal import require_valid, require_positive


@fieldwise_init
struct SvgFillRule(Equatable, ImplicitlyCopyable, Writable):
    """An SVG `fill-rule`, as a type rather than a bare int.

    `create_shapes_with_rule` refuses one that is not valid.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is `nonzero` or `evenodd`."""
        return (
            self.value >= SVG_NONZERO.value and self.value <= SVG_EVENODD.value
        )


comptime SVG_NONZERO = SvgFillRule(0)
comptime SVG_EVENODD = SvgFillRule(1)


def svg_fill_rule(name: String) raises -> SvgFillRule:
    """Return the fill rule a style names.

    Args:
        name: `nonzero`, `evenodd`, or empty for `nonzero`.

    Returns:
        The rule.

    Raises:
        Error: If the name is another word, which three.js does not
            implement.
    """
    var nonzero = name == "" or name == "nonzero"
    if nonzero:
        return SVG_NONZERO
    if name == "evenodd":
        return SVG_EVENODD
    raise Error('SVG: fill-rule "' + name + '" is not implemented')


@fieldwise_init
struct SvgLineJoin(Equatable, ImplicitlyCopyable, Writable):
    """An SVG `stroke-linejoin`, as a type rather than a bare int.

    `points_to_stroke` refuses one that is not valid.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the four joins."""
        return self.value >= SVG_JOIN_MITER.value and (
            self.value <= SVG_JOIN_BEVEL.value
        )


comptime SVG_JOIN_MITER = SvgLineJoin(0)
comptime SVG_JOIN_MITER_CLIP = SvgLineJoin(1)
comptime SVG_JOIN_ROUND = SvgLineJoin(2)
comptime SVG_JOIN_BEVEL = SvgLineJoin(3)


@fieldwise_init
struct SvgLineCap(Equatable, ImplicitlyCopyable, Writable):
    """An SVG `stroke-linecap`, as a type rather than a bare int.

    `points_to_stroke` refuses one that is not valid.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three caps."""
        return self.value >= SVG_CAP_BUTT.value and (
            self.value <= SVG_CAP_SQUARE.value
        )


comptime SVG_CAP_BUTT = SvgLineCap(0)
comptime SVG_CAP_ROUND = SvgLineCap(1)
comptime SVG_CAP_SQUARE = SvgLineCap(2)


def svg_line_join(name: String) -> SvgLineJoin:
    """Return the join a style names, as three.js's `switch` reads it.

    Args:
        name: `bevel`, `round`, `miter-clip`, or anything else for a
            miter.

    Returns:
        The join.
    """
    if name == "bevel":
        return SVG_JOIN_BEVEL
    if name == "round":
        return SVG_JOIN_ROUND
    if name == "miter-clip":
        return SVG_JOIN_MITER_CLIP
    return SVG_JOIN_MITER


def svg_line_cap(name: String) -> SvgLineCap:
    """Return the cap a style names, as three.js's `switch` reads it.

    Args:
        name: `round`, `square`, or anything else for a butt.

    Returns:
        The cap.
    """
    if name == "round":
        return SVG_CAP_ROUND
    if name == "square":
        return SVG_CAP_SQUARE
    return SVG_CAP_BUTT


struct SvgStrokeStyle(Copyable, Movable):
    """What `points_to_stroke` reads of a style, three.js's
    `getStrokeStyle` result."""

    # In user units.
    var width: Float64
    var join: SvgLineJoin
    var cap: SvgLineCap
    # In multiples of the width.
    var miter_limit: Float64

    def __init__(
        out self,
        width: Float64 = 1,
        join: SvgLineJoin = SVG_JOIN_MITER,
        cap: SvgLineCap = SVG_CAP_BUTT,
        miter_limit: Float64 = 4,
    ):
        """Make a stroke style, three.js's `getStrokeStyle` and its
        defaults.

        Args:
            width: The stroke's width.
            join: How corners are drawn.
            cap: How open ends are drawn.
            miter_limit: The longest miter, in widths.
        """
        self.width = width
        self.join = join
        self.cap = cap
        self.miter_limit = miter_limit

    def __init__(out self, style: SvgStyle):
        """Take the stroke of a parsed style.

        Args:
            style: The style.
        """
        self.width = style.stroke_width
        self.join = svg_line_join(style.stroke_line_join)
        self.cap = svg_line_cap(style.stroke_line_cap)
        self.miter_limit = style.stroke_miter_limit


struct SvgShape(Copyable, Movable):
    """A filled outline with holes, three.js's `Shape` as `toShapes`
    makes it."""

    var outline: SvgSubPath
    var holes: List[SvgSubPath]

    def __init__(out self, var outline: SvgSubPath):
        """Make a shape with no holes.

        Args:
            outline: Its outline.
        """
        self.outline = outline^
        self.holes = List[SvgSubPath]()

    def to_shape(self) raises -> Shape:
        """Return this shape as a `math.path.Shape`, for `shape_geometry`.

        Returns:
            The shape; see `SvgSubPath.to_path`.

        Raises:
            Error: If an outline has nothing drawn on it.
        """
        var shape = Shape(self.outline.to_path())
        for hole in self.holes:
            shape.add_hole(hole.to_path())
        return shape^


def shape_area(contour: List[SvgVector]) -> Float64:
    """Return the signed area of a contour, three.js's `ShapeUtils.area`.

    Args:
        contour: The points.

    Returns:
        The area, positive when the contour runs counterclockwise.
    """
    var n = len(contour)
    var a = Float64(0)
    var p = n - 1
    for q in range(n):
        # Each product is rounded, so that a contour that comes back on
        # itself has an area of exactly zero, as in JavaScript.
        a += rounded_product(contour[p][0], contour[q][1]) - rounded_product(
            contour[q][0], contour[p][1]
        )
        p = q
    return a * 0.5


@fieldwise_init
struct _Entry(Copyable, Movable):
    """One outline as `toShapes` sorts it."""

    var sub: Int
    var points: List[SvgVector]
    var low: SvgVector
    var high: SvgVector
    var inside: SvgVector
    var area: Float64
    var winding: Int
    # The entry around this one, or -1.
    var container: Int
    var excluded: Bool
    var hole: Bool

    def holds(self, other: Self) -> Bool:
        """Return whether another outline's box is inside this one's, and
        its interior point inside this outline."""
        return (
            self.low[0] <= other.low[0]
            and other.high[0] <= self.high[0]
            and self.low[1] <= other.low[1]
            and other.high[1] <= self.high[1]
            and _in_polygon(other.inside, self.points)
        )


def _crosses(a: SvgVector, b: SvgVector, y: Float64) -> Bool:
    """Return whether an edge crosses a horizontal line, each vertex
    counted once."""
    return (a[1] > y) != (b[1] > y)


def _crossing(a: SvgVector, b: SvgVector, y: Float64) -> Float64:
    """Return the x at which an edge crosses a horizontal line, for an edge
    that `_crosses` it."""
    return a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1])


def _in_polygon(p: SvgVector, polygon: List[SvgVector]) -> Bool:
    """Return whether a point is inside a polygon by the even-odd rule,
    three.js's `pointInPolygon`."""
    var inside = False
    var j = len(polygon) - 1
    # An entry has three points or more: the loop always runs.
    for i in range(len(polygon)):  # pragma: no branch
        var a = polygon[i]
        var b = polygon[j]
        if _crosses(a, b, p[1]):
            if p[0] < _crossing(a, b, p[1]):
                inside = not inside
        j = i
    return inside


def _interior_point(polygon: List[SvgVector], center: SvgVector) -> SvgVector:
    """Return a point inside a polygon, three.js's `getInteriorPoint`: the
    middle of its box, or the middle of the first run of the horizontal
    line through that middle."""
    if _in_polygon(center, polygon):
        return center
    var found = List[Float64]()
    # An entry has three points or more: the loop always runs.
    for i in range(len(polygon)):  # pragma: no branch
        var a = polygon[i]
        var b = polygon[(i + 1) % len(polygon)]
        if _crosses(a, b, center[1]):
            found.append(_crossing(a, b, center[1]))
    # None for a coordinate that is not a number.
    if len(found) < 2:
        return center
    sort(found)
    return SvgVector((found[0] + found[1]) / 2, center[1])


def _filled(winding: Int, rule: SvgFillRule) -> Bool:
    """Return whether a winding number is inside the fill."""
    return winding != 0 if rule == SVG_NONZERO else winding % 2 != 0


def _entry(sub: Int, var points: List[SvgVector], area: Float64) -> _Entry:
    """Return an outline ready to be sorted, on its own so far."""
    var low = points[0]
    var high = points[0]
    # An entry has three points or more: the loop always runs.
    for p in points:  # pragma: no branch
        low = min(low, p)
        high = max(high, p)
    var inside = _interior_point(points, (low + high) * 0.5)
    return _Entry(
        sub,
        points^,
        low,
        high,
        inside,
        abs(area),
        -1 if area < 0 else 1,
        -1,
        False,
        False,
    )


def _contain(mut entries: List[_Entry], i: Int, rule: SvgFillRule):
    """Find the entry around entry `i`, among the larger ones before it, and
    leave entry `i` out if its edge does not change what is filled."""
    var around = 0
    for j in range(i - 1, -1, -1):
        if not entries[j].holds(entries[i]):
            continue
        entries[i].container = (
            entries[j].container if entries[j].excluded else j
        )
        around = entries[j].winding
        entries[i].winding += around
        break
    entries[i].excluded = _filled(entries[i].winding, rule) == _filled(
        around, rule
    )


def create_shapes_with_rule(
    shape_path: SvgShapePath, rule: SvgFillRule
) raises -> List[SvgShape]:
    """Sort a shape path's outlines into shapes with holes by a fill rule,
    three.js's `ShapePath.toShapes`.

    Args:
        shape_path: The outlines.
        rule: `SVG_NONZERO` or `SVG_EVENODD`.

    Returns:
        One shape for each outline that is not a hole, the largest first,
        each with its holes. An outline of fewer than three points or of no
        area is left out, and so is one whose edge has the fill on both
        sides.

    Raises:
        Error: If the rule is not valid.
    """
    require_valid(rule.is_valid(), "SVG: a fill rule that is not valid")
    var entries = List[_Entry]()
    for sub in range(len(shape_path.sub_paths)):
        var points = shape_path.sub_paths[sub].get_points()
        if len(points) < 3:
            continue
        var area = shape_area(points)
        if area == 0:
            continue
        var entry = _entry(sub, points^, area)
        # The largest first, and equal ones in order.
        var at = len(entries)
        while at > 0 and entries[at - 1].area < entry.area:
            at -= 1
        entries.insert(at, entry^)
    var shapes = List[SvgShape]()
    # The shape each entry made, or -1.
    var made = List[Int](length=len(entries), fill=-1)
    for i in range(len(entries)):
        _contain(entries, i, rule)
        if entries[i].excluded:
            continue
        var outline = shape_path.sub_paths[entries[i].sub].copy()
        outline.auto_close = False
        var container = entries[i].container
        # A container comes first, so its part is known.
        entries[i].hole = container >= 0 and not entries[container].hole
        if entries[i].hole:
            shapes[made[container]].holes.append(outline^)
        else:
            made[i] = len(shapes)
            shapes.append(SvgShape(outline^))
    return shapes^


def create_shapes(shape_path: SvgShapePath) raises -> List[SvgShape]:
    """Sort a shape path's outlines into shapes with holes, three.js's
    `ShapePath.toShapes`, by the path's own `fill-rule`.

    Args:
        shape_path: The outlines, with their style.

    Returns:
        See `create_shapes_with_rule`.

    Raises:
        Error: If the fill rule is not `nonzero` or `evenodd`, or for
            anything `create_shapes_with_rule` refuses.
    """
    return create_shapes_with_rule(
        shape_path, svg_fill_rule(shape_path.style.fill_rule)
    )


struct SvgStroke(Movable):
    """The triangles of a stroke, three.js's `pointsToStrokeWithBuffers`
    buffers."""

    # Three values a vertex: x, y and a zero.
    var vertices: List[Float64]
    # Three values a vertex: 0, 0, 1.
    var normals: List[Float64]
    # Two values a vertex.
    var uvs: List[Float64]
    # What three.js returns: three times the vertices.
    var count: Int

    def __init__(out self):
        """Start with no triangles."""
        self.vertices = List[Float64]()
        self.normals = List[Float64]()
        self.uvs = List[Float64]()
        self.count = 0

    def to_geometry(self) raises -> BufferGeometry:
        """Return the stroke as a geometry, three.js's `pointsToStroke`.

        Returns:
            A geometry with `position`, `normal` and `uv`.

        Raises:
            Error: If the stroke has no triangles, where three.js returns
                `null`.
        """
        if self.count == 0:
            raise Error("SVG: a stroke with no triangles")
        var geometry = BufferGeometry()
        geometry.set_attribute(
            String(POSITION), BufferAttribute(_f32(self.vertices), 3)
        )
        geometry.set_attribute(
            String(NORMAL), BufferAttribute(_f32(self.normals), 3)
        )
        geometry.set_attribute(String(UV), BufferAttribute(_f32(self.uvs), 2))
        return geometry^


def _f32(values: List[Float64]) -> List[Float32]:
    """Return values narrowed to `Float32`, as a `Float32BufferAttribute`
    holds them."""
    var out = List[Float32](capacity=len(values))
    # A stroke with triangles has values: the loop always runs.
    for v in values:  # pragma: no branch
        out.append(Float32(v))
    return out^


def _length(v: SvgVector) -> Float64:
    """Return a vector's length, three.js's `Vector2.length`."""
    return length2(v[0], v[1])


def _normalize(v: SvgVector) -> SvgVector:
    """Return a vector of length one, three.js's `normalize`: it divides by
    the length, or by one for a zero vector, as a multiply by the
    reciprocal."""
    # Retain JavaScript's separate product roundings at semicircle caps.
    var squared = fma(v[0], v[0], Float64(0)) + fma(v[1], v[1], Float64(0))
    if _ordinary_squared(squared) or squared != squared:
        return v * (1 / sqrt(squared))
    var unit = normalized2(v[0], v[1])
    return SvgVector(unit[0], unit[1])


def _dot(a: SvgVector, b: SvgVector) -> Float64:
    """Return the dot product."""
    return fma(a[0], b[0], Float64(0)) + fma(a[1], b[1], Float64(0))


def _cross(a: SvgVector, b: SvgVector) -> Float64:
    """Return the cross product, each product rounded."""
    return fma(a[0], b[1], Float64(0)) - fma(a[1], b[0], Float64(0))


def _normal(p1: SvgVector, p2: SvgVector) -> SvgVector:
    """Return the left normal of the edge from `p1` to `p2`, three.js's
    `getNormal`."""
    var r = p2 - p1
    if isfinite(r[0]) and isfinite(r[1]):
        return _normalize(SvgVector(-r[1], r[0]))
    var direction = normalized_difference2(p1[0], p1[1], p2[0], p2[1])
    return SvgVector(-direction[1], direction[0])


def _rotate_around(
    v: SvgVector, center: SvgVector, angle: Float64
) -> SvgVector:
    """Return a point turned about a center, three.js's `rotateAround`."""
    var c = cos(angle)
    var s = sin(angle)
    var x = v[0] - center[0]
    var y = v[1] - center[1]
    return SvgVector(x * c - y * s + center[0], x * s + y * c + center[1])


def remove_duplicated_points(
    points: List[SvgVector], min_distance: Float64
) -> List[SvgVector]:
    """Return the points with each one closer than `min_distance` to the
    next removed, three.js's `removeDuplicatedPoints`. The first and last
    points stay.

    Args:
        points: The points.
        min_distance: The distance below which two points are one.

    Returns:
        The points left.
    """
    var n = len(points)
    var dup = False
    for i in range(1, n - 1):
        if _length(points[i] - points[i + 1]) < min_distance:
            dup = True
            break
    if not dup:
        return points.copy()
    var out = List[SvgVector]()
    out.append(points[0])
    for i in range(1, n - 1):  # pragma: no branch
        if _length(points[i] - points[i + 1]) >= min_distance:
            out.append(points[i])
    out.append(points[n - 1])
    return out^


struct _Stroker:
    """The state of three.js's `pointsToStrokeWithBuffers`, its closures'
    shared variables as fields."""

    var out: SvgStroke
    var style: SvgStrokeStyle
    var arc_divisions: Int
    var t1: SvgVector
    var t2: SvgVector
    var t3: SvgVector
    var t4: SvgVector
    var t5: SvgVector
    var t6: SvgVector
    var t7: SvgVector
    var last_l: SvgVector
    var last_r: SvgVector
    var point0_l: SvgVector
    var point0_r: SvgVector
    var current_l: SvgVector
    var current_r: SvgVector
    var next_l: SvgVector
    var next_r: SvgVector
    var inner: SvgVector
    var outer: SvgVector
    var u0: Float64
    var u1: Float64

    def __init__(out self, style: SvgStrokeStyle, arc_divisions: Int):
        """Start with every point at the origin."""
        self.out = SvgStroke()
        self.style = style.copy()
        self.arc_divisions = arc_divisions
        var zero = SvgVector(0, 0)
        self.t1 = zero
        self.t2 = zero
        self.t3 = zero
        self.t4 = zero
        self.t5 = zero
        self.t6 = zero
        self.t7 = zero
        self.last_l = zero
        self.last_r = zero
        self.point0_l = zero
        self.point0_r = zero
        self.current_l = zero
        self.current_r = zero
        self.next_l = zero
        self.next_r = zero
        self.inner = zero
        self.outer = zero
        self.u0 = 0
        self.u1 = 0

    def take(deinit self) -> SvgStroke:
        """Return the triangles."""
        return self.out^

    def add(mut self, p: SvgVector, u: Float64, v: Float64):
        """Add one vertex, three.js's `addVertex`."""
        self.out.vertices.append(p[0])
        self.out.vertices.append(p[1])
        self.out.vertices.append(0)
        self.out.normals.append(0)
        self.out.normals.append(0)
        self.out.normals.append(1)
        self.out.uvs.append(u)
        self.out.uvs.append(v)
        self.out.count += 3

    def put(mut self, p: SvgVector, at: Int):
        """Overwrite a vertex's x and y, three.js's `toArray(vertices, at)`."""
        self.out.vertices[at] = p[0]
        self.out.vertices[at + 1] = p[1]

    def collapse_flipped(mut self):
        """Flatten each triangle that turns clockwise: its neighbors cover
        what it covers."""
        ref v = self.out.vertices
        for t in range(0, len(v), 9):  # pragma: no branch
            var a = SvgVector(v[t], v[t + 1])
            var b = SvgVector(v[t + 3], v[t + 4])
            var c = SvgVector(v[t + 6], v[t + 7])
            # Twice `ShapeUtils.area`, added in its order.
            if _cross(c, a) + _cross(a, b) + _cross(b, c) < 0:
                v[t + 3] = a[0]
                v[t + 4] = a[1]

    def sector(
        mut self,
        center: SvgVector,
        p1: SvgVector,
        p2: SvgVector,
        u: Float64,
        v: Float64,
    ):
        """Add a fan of triangles round a center from `p1` to `p2`,
        three.js's `makeCircularSector`."""
        self.t1 = _normalize(p1 - center)
        self.t2 = _normalize(p2 - center)
        var angle = pi
        var dot = _dot(self.t1, self.t2)
        if abs(dot) < 1:
            angle = abs(acos(dot))
        angle /= Float64(self.arc_divisions)
        self.t3 = p1
        for _ in range(self.arc_divisions - 1):
            self.t4 = _rotate_around(self.t3, center, angle)
            self.add(self.t3, u, v)
            self.add(self.t4, u, v)
            self.add(center, u, 0.5)
            self.t3 = self.t4
        self.add(self.t4, u, v)
        self.add(p2, u, v)
        self.add(center, u, 0.5)

    def segment(mut self):
        """Add a segment's two triangles, three.js's
        `makeSegmentTriangles`."""
        self.add(self.last_r, self.u0, 1)
        self.add(self.last_l, self.u0, 0)
        self.add(self.current_l, self.u1, 0)
        self.add(self.last_r, self.u0, 1)
        self.add(self.current_l, self.u1, 0)
        self.add(self.current_r, self.u1, 1)

    def bevel(
        mut self, left: Bool, modified: Bool, u: Float64, current: SvgVector
    ):
        """Add a bevel join, three.js's `makeSegmentWithBevelJoin`."""
        if modified:
            if left:
                self.add(self.last_r, self.u0, 1)
                self.add(self.last_l, self.u0, 0)
                self.add(self.current_l, self.u1, 0)
                self.add(self.last_r, self.u0, 1)
                self.add(self.current_l, self.u1, 0)
                self.add(self.inner, self.u1, 1)
                self.add(self.current_l, u, 0)
                self.add(self.next_l, u, 0)
                self.add(self.inner, u, 0.5)
            else:
                self.add(self.last_r, self.u0, 1)
                self.add(self.last_l, self.u0, 0)
                self.add(self.current_r, self.u1, 1)
                self.add(self.last_l, self.u0, 0)
                self.add(self.inner, self.u1, 0)
                self.add(self.current_r, self.u1, 1)
                self.add(self.current_r, u, 1)
                self.add(self.inner, u, 0)
                self.add(self.next_r, u, 1)
        elif left:
            self.add(self.current_l, u, 0)
            self.add(self.next_l, u, 0)
            self.add(current, u, 0.5)
        else:
            self.add(self.current_r, u, 1)
            self.add(current, u, 0.5)
            self.add(self.next_r, u, 1)

    def middle(mut self, left: Bool, modified: Bool, current: SvgVector):
        """Add a segment with a middle section, three.js's
        `createSegmentTrianglesWithMiddleSection`."""
        if not modified:
            return
        if left:
            self.add(self.last_r, self.u0, 1)
            self.add(self.last_l, self.u0, 0)
            self.add(self.current_l, self.u1, 0)
            self.add(self.last_r, self.u0, 1)
            self.add(self.current_l, self.u1, 0)
            self.add(self.inner, self.u1, 1)
            self.add(self.current_l, self.u0, 0)
            self.add(current, self.u1, 0.5)
            self.add(self.inner, self.u1, 1)
            self.add(current, self.u1, 0.5)
            self.add(self.next_l, self.u0, 0)
            self.add(self.inner, self.u1, 1)
        else:
            self.add(self.last_r, self.u0, 1)
            self.add(self.last_l, self.u0, 0)
            self.add(self.current_r, self.u1, 1)
            self.add(self.last_l, self.u0, 0)
            self.add(self.inner, self.u1, 0)
            self.add(self.current_r, self.u1, 1)
            self.add(self.current_r, self.u0, 1)
            self.add(self.inner, self.u1, 0)
            self.add(current, self.u1, 0.5)
            self.add(current, self.u1, 0.5)
            self.add(self.inner, self.u1, 0)
            self.add(self.next_r, self.u0, 1)

    def cap(
        mut self,
        center: SvgVector,
        p1: SvgVector,
        p2: SvgVector,
        left: Bool,
        start: Bool,
        u: Float64,
    ):
        """Add a cap at an end, three.js's `addCapGeometry`."""
        if self.style.cap == SVG_CAP_ROUND:
            if start:
                self.sector(center, p2, p1, u, 0.5)
            else:
                self.sector(center, p1, p2, u, 0.5)
        elif self.style.cap == SVG_CAP_SQUARE:
            if start:
                self.t1 = p1 - center
                self.t2 = SvgVector(self.t1[1], -self.t1[0])
                self.t3 = self.t1 + self.t2 + center
                self.t4 = self.t2 - self.t1 + center
                if left:
                    self.put(self.t3, 3)
                    self.put(self.t4, 0)
                    self.put(self.t4, 9)
                else:
                    self.put(self.t3, 3)
                    if self.out.uvs[7] == 1:
                        self.put(self.t4, 9)
                    else:
                        self.put(self.t3, 9)
                    self.put(self.t4, 0)
            else:
                self.t1 = p2 - center
                self.t2 = SvgVector(self.t1[1], -self.t1[0])
                self.t3 = self.t1 + self.t2 + center
                self.t4 = self.t2 - self.t1 + center
                var vl = len(self.out.vertices)
                if left:
                    self.put(self.t3, vl - 3)
                    self.put(self.t4, vl - 6)
                    self.put(self.t4, vl - 12)
                else:
                    self.put(self.t4, vl - 6)
                    self.put(self.t3, vl - 3)
                    self.put(self.t4, vl - 12)


def _no_length(points: List[SvgVector], min_distance: Float64) -> Bool:
    """Return True for one point, or for two that are one, three.js's
    `isZeroLength`."""
    if len(points) == 1:
        return True
    return len(points) == 2 and _length(points[0] - points[1]) < min_distance


def points_to_stroke(
    points_in: List[SvgVector],
    style: SvgStrokeStyle,
    arc_divisions: Int = 12,
    min_distance: Float64 = 0.001,
) raises -> SvgStroke:
    """Return the triangles of a stroke along points, three.js's
    `pointsToStrokeWithBuffers`.

    Args:
        points_in: The points; closed when the last equals the first. One
            point, or two that are one, is a dot with a round or a square
            cap.
        style: The stroke's width, join, cap and miter limit.
        arc_divisions: How many triangles a round join or cap takes.
        min_distance: Points closer than this are one.

    Returns:
        The triangles. None when fewer than two points are left and the
        caps are butt.

    Raises:
        Error: If the join or the cap is not valid, or `arc_divisions` is
            below one.
    """
    var refused = not style.join.is_valid() or not style.cap.is_valid()
    if refused:
        raise Error("SVG: a stroke join or cap that is not valid")
    require_positive(
        arc_divisions, "SVG: a stroke needs at least one arc division"
    )
    var points = remove_duplicated_points(points_in, min_distance)
    # A stroke of no length is a dot along x, when its caps draw.
    if style.cap != SVG_CAP_BUTT and _no_length(points, min_distance):
        points = [points[0], points[0] + SvgVector(min_distance, 0)]
    var n = len(points)
    var s = _Stroker(style, arc_divisions)
    if n < 2:
        return s^.take()
    var is_closed = same_point(points[0], points[n - 1])
    var current = points[0]
    var previous = points[0]
    var half = style.width / 2
    var delta_u = 1 / Float64(n - 1)
    var modified = False
    var left = False
    var is_miter = False
    var initial_left = False

    s.t1 = _normal(points[0], points[1]) * half
    s.last_l = points[0] - s.t1
    s.last_r = points[0] + s.t1
    s.point0_l = s.last_l
    s.point0_r = s.last_r

    # Two points or more: the loop always runs.
    for i in range(1, n):  # pragma: no branch
        current = points[i]
        var has_next = True
        var next = points[0]
        if i == n - 1:
            has_next = is_closed
            if is_closed:
                next = points[1]
        else:
            next = points[i + 1]
        s.t1 = _normal(previous, current)
        var normal1 = s.t1
        s.t3 = normal1 * half
        s.current_l = current - s.t3
        s.current_r = current + s.t3
        s.u1 = s.u0 + delta_u
        modified = False
        if has_next:
            s.t2 = _normal(current, next)
            s.t3 = s.t2 * half
            s.next_l = current - s.t3
            s.next_r = current + s.t3
            left = True
            s.t3 = next - previous
            if _dot(normal1, s.t3) < 0:
                left = False
            if i == 1:
                initial_left = left
            s.t3 = _normalize(next - current)
            var dot = abs(_dot(normal1, s.t3))
            if dot > JS_EPSILON:
                var miter_side = half / dot
                s.t3 = s.t3 * -miter_side
                s.t4 = current - previous
                s.t5 = _normalize(s.t4) * miter_side + s.t3
                s.inner = -s.t5
                var miter_length2 = _length(s.t5)
                var prev_length = _length(s.t4)
                s.t4 = s.t4 * (1 / prev_length)
                s.t6 = next - current
                var next_length = _length(s.t6)
                s.t6 = s.t6 * (1 / next_length)
                var clear = -_dot(s.t4, s.inner) < prev_length and (
                    _dot(s.t6, s.inner) < next_length
                )
                if clear:
                    modified = True
                s.outer = s.t5 + current
                s.inner = s.inner + current
                if modified:
                    # An inner point that folds the segment over itself is
                    # put on the segment's own inner corner.
                    var corner = s.last_r if left else s.last_l
                    var outer = s.outer - corner
                    var inner = s.inner - corner
                    var fold = _cross(outer, inner)
                    if fold < 0 if left else fold > 0:
                        s.inner = corner
                is_miter = False
                if modified:
                    if left:
                        s.next_r = s.inner
                        s.current_r = s.inner
                    else:
                        s.next_l = s.inner
                        s.current_l = s.inner
                else:
                    s.segment()
                if style.join == SVG_JOIN_BEVEL:
                    s.bevel(left, modified, s.u1, current)
                elif style.join == SVG_JOIN_ROUND:
                    s.middle(left, modified, current)
                    if left:
                        s.sector(current, s.current_l, s.next_l, s.u1, 0)
                    else:
                        s.sector(current, s.next_r, s.current_r, s.u1, 1)
                else:
                    var fraction = half * style.miter_limit / miter_length2
                    if fraction < 1:
                        if style.join != SVG_JOIN_MITER_CLIP:
                            s.bevel(left, modified, s.u1, current)
                        else:
                            s.middle(left, modified, current)
                            _miter_clip(s, left, fraction, current)
                    else:
                        _miter(s, left, modified, current)
                        is_miter = True
            else:
                s.segment()
        else:
            s.segment()
        var first_cap = not is_closed and i == n - 1
        if first_cap:
            s.cap(points[0], s.point0_l, s.point0_r, left, True, s.u0)
        s.u0 = s.u1
        previous = current
        s.last_l = s.next_l
        s.last_r = s.next_r

    if not is_closed:
        s.cap(current, s.current_l, s.current_r, left, False, s.u1)
    elif modified:
        var last_outer = s.outer
        var last_inner = s.inner
        if initial_left != left:
            last_outer = s.inner
            last_inner = s.outer
        # three.js adjusts the first segment when the path ends on a miter,
        # or when the first join is on the same side as the last.
        var adjust = is_miter or initial_left == left
        if adjust:
            if left:
                s.put(last_inner, 0)
                s.put(last_inner, 9)
                if is_miter:
                    s.put(last_outer, 3)
            else:
                s.put(last_inner, 3)
                s.put(last_inner, 9)
                if is_miter:
                    s.put(last_outer, 0)
    s.collapse_flipped()
    return s^.take()


def _miter_clip(
    mut s: _Stroker, left: Bool, fraction: Float64, current: SvgVector
):
    """Add a clipped miter join, three.js's `miter-clip` branch."""
    if left:
        s.t6 = (s.outer - s.current_l) * fraction + s.current_l
        s.t7 = (s.outer - s.next_l) * fraction + s.next_l
        s.add(s.current_l, s.u1, 0)
        s.add(s.t6, s.u1, 0)
        s.add(current, s.u1, 0.5)
        s.add(current, s.u1, 0.5)
        s.add(s.t6, s.u1, 0)
        s.add(s.t7, s.u1, 0)
        s.add(current, s.u1, 0.5)
        s.add(s.t7, s.u1, 0)
        s.add(s.next_l, s.u1, 0)
    else:
        s.t6 = (s.outer - s.current_r) * fraction + s.current_r
        s.t7 = (s.outer - s.next_r) * fraction + s.next_r
        s.add(s.current_r, s.u1, 1)
        s.add(current, s.u1, 0.5)
        s.add(s.t6, s.u1, 1)
        s.add(current, s.u1, 0.5)
        s.add(s.t7, s.u1, 1)
        s.add(s.t6, s.u1, 1)
        s.add(current, s.u1, 0.5)
        s.add(s.next_r, s.u1, 1)
        s.add(s.t7, s.u1, 1)


def _miter(mut s: _Stroker, left: Bool, modified: Bool, current: SvgVector):
    """Add a miter join, three.js's `miter` branch within its limit."""
    if modified:
        if left:
            s.add(s.last_r, s.u0, 1)
            s.add(s.last_l, s.u0, 0)
            s.add(s.outer, s.u1, 0)
            s.add(s.last_r, s.u0, 1)
            s.add(s.outer, s.u1, 0)
            s.add(s.inner, s.u1, 1)
            s.next_l = s.outer
        else:
            s.add(s.last_r, s.u0, 1)
            s.add(s.last_l, s.u0, 0)
            s.add(s.outer, s.u1, 1)
            s.add(s.last_l, s.u0, 0)
            s.add(s.inner, s.u1, 0)
            s.add(s.outer, s.u1, 1)
            s.next_r = s.outer
    elif left:
        s.add(s.current_l, s.u1, 0)
        s.add(s.outer, s.u1, 0)
        s.add(current, s.u1, 0.5)
        s.add(current, s.u1, 0.5)
        s.add(s.outer, s.u1, 0)
        s.add(s.next_l, s.u1, 0)
    else:
        s.add(s.current_r, s.u1, 1)
        s.add(current, s.u1, 0.5)
        s.add(s.outer, s.u1, 1)
        s.add(current, s.u1, 0.5)
        s.add(s.next_r, s.u1, 1)
        s.add(s.outer, s.u1, 1)
