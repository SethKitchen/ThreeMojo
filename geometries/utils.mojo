# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Whole-geometry operations, from three.js
`examples/jsm/utils/BufferGeometryUtils.js`.

`merge_geometries` joins several geometries into one, so that many small
parts draw as one mesh. `merge_vertices` welds the vertices that agree on
every attribute and gives the result an index. `to_creased_normals` gives
a surface smooth normals across its gentle edges and sharp ones across
its creases.

The three.js methods these sit beside -- `toNonIndexed`, `center` and
`computeTangents` -- are methods of `BufferGeometry` there and here.

## Keys, not a search

Both welding functions find a vertex's partners by a key made of its
numbers rounded to a step, as three.js does, and not by comparing every
vertex with every other. The rounding is three.js's own: a number is
scaled, and truncated toward zero, which is what JavaScript's `~~` does.
Two numbers a step apart can therefore land on either side of a rounding
boundary and stay apart, in three.js and here.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from core.ordinal import require_positive
from math.finite import require_non_negative_finite
from math.norm import rounded_dot3, rounded_product
from std.hash import Hasher

from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import (
    BufferGeometry,
    MaterialIndex,
    require_vertex_index,
    NORMAL,
    POSITION,
)
from geometries.attribute_utils import merge_attributes
from math.vector3 import Vector3
from std.collections import Dict
from std.math import cos, isnan, log10, sqrt
from units.si import Angle, Angle64, DEGREE64

# The tolerance three.js's `mergeVertices` defaults to. A plain number and
# not a `Length`, because it is applied to every attribute in that
# attribute's own units: meters for a position, nothing for a normal or a
# texture coordinate.
comptime DEFAULT_TOLERANCE = Float64(1e-4)
# The smallest tolerance `merge_vertices` uses: JavaScript's
# `Number.EPSILON`, which three.js raises a smaller one to.
comptime EPSILON = Float64(2.220446049250313e-16)
# The angle three.js's `toCreasedNormals` defaults `creaseAngle` to: a
# third of a half turn, `Math.PI / 3`. It is held in doubles, as three.js
# holds it. In `Float32` it is a little wider, and the sides of a
# hexagonal prism, which turn by sixty degrees, come out smooth.
comptime DEFAULT_CREASE = Angle64(60.0, DEGREE64)
# What `to_creased_normals` divides by its tolerance to scale a position
# before it truncates it: three.js's `1 + 1e-10`.
comptime CREASE_HASH = Float64(1 + 1e-10)
# The largest magnitude a key is clamped to, so that a scaled number
# beyond what an `Int` holds still makes a key rather than an undefined
# conversion. JavaScript's `~~` wraps at two to the thirty-first instead.
comptime KEY_LIMIT = Float64(9.0e18)


def truncated(value: Float64) -> Int:
    """Return a number truncated toward zero, as JavaScript's `~~` does.

    Args:
        value: Any number.

    Returns:
        Its whole part, zero for a NaN as `~~` gives, and at most
        `KEY_LIMIT` in magnitude.
    """
    if isnan(value):
        return 0
    return Int(max(min(value, KEY_LIMIT), -KEY_LIMIT))


def merge_geometries(
    geometries: List[BufferGeometry], use_groups: Bool = False
) raises -> BufferGeometry:
    """Return one geometry holding every geometry given, three.js's
    `mergeGeometries`.

    The attributes are joined end to end, in the first geometry's order.
    An index is joined the same way, each part's entries moved past the
    vertices of the parts before it. Morph targets are joined target by
    target.

    With `use_groups`, the result has one group per part, and part `i`
    wears material `i`. The parts' own groups are not kept, as in three.js.

    Args:
        geometries: The parts, at least one. All of them must be indexed or
            none; all must carry the same attributes with the same item
            sizes, and the same morph targets.
        use_groups: Whether to add one group per part.

    Returns:
        The merged geometry.

    Raises:
        Error: If no geometry is given, if a part is instanced, if the
            parts do not match as above, if a part has no positions, or if
            an index entry points past its part's last vertex.
    """
    require_positive(len(geometries), "Merging needs at least one geometry")
    # The empty list was refused above, so this runs once at least.
    for part in range(len(geometries)):  # pragma: no branch
        if geometries[part].instanced:
            raise Error("An instanced geometry is not merged")
    ref first = geometries[0]
    for part in range(1, len(geometries)):
        ref other = geometries[part]
        if other.is_indexed() != first.is_indexed():
            raise Error("Merged geometries must all be indexed, or none")
        if other.attribute_count() != first.attribute_count():
            raise Error("Merged geometries must carry the same attributes")
        for slot in range(first.attribute_count()):
            ref name = first.names[slot]
            if not other.has_attribute(name):
                raise Error("Merged geometries must carry the same attributes")
            if (
                other.attribute_view(name).item_size
                != first.values[slot].item_size
            ):
                raise Error("A merged attribute must keep its item size")
        if other.morph_count() != first.morph_count():
            raise Error("Merged geometries must carry the same morph targets")
        if other.has_morph_normals() != first.has_morph_normals():
            raise Error("Merged morph targets must all carry normals, or none")
        if other.has_morph_colors() != first.has_morph_colors():
            raise Error("Merged morph targets must all carry colors, or none")
        for target in range(len(first.morph_colors)):
            if (
                other.morph_colors[target].item_size
                != first.morph_colors[target].item_size
            ):
                raise Error("A merged color target must keep its item size")
        if other.morph_relative != first.morph_relative:
            raise Error("Merged morph targets must all be relative, or none")

    var merged = BufferGeometry()
    var index = List[Int]()
    var vertices = 0
    var stream = 0
    # The empty list was refused above, so there is a first part.
    for part in range(len(geometries)):  # pragma: no branch
        ref geometry = geometries[part]
        var count = geometry.vertex_count()
        # Runs no times for a part without an index.
        for entry in range(len(geometry.index)):
            require_vertex_index(geometry.index[entry], count)
            index.append(geometry.index[entry] + vertices)
        if use_groups:
            var span = geometry.stream_length()
            merged.add_group(stream, span, MaterialIndex(part))
            stream += span
        vertices += count
    # `vertex_count` raised above for a part with no attributes, so the
    # first part carries one at least.
    for slot in range(first.attribute_count()):  # pragma: no branch
        ref name = first.names[slot]
        var attributes = List[BufferAttribute]()
        for part in range(len(geometries)):  # pragma: no branch
            attributes.append(geometries[part].clone_attribute(name))
        merged.set_attribute(name, merge_attributes(attributes))
    for target in range(first.morph_count()):
        var attributes = List[BufferAttribute]()
        for part in range(len(geometries)):  # pragma: no branch
            attributes.append(geometries[part].morph_positions[target].clone())
        merged.morph_positions.append(merge_attributes(attributes))
    for target in range(len(first.morph_normals)):
        var attributes = List[BufferAttribute]()
        for part in range(len(geometries)):  # pragma: no branch
            attributes.append(geometries[part].morph_normals[target].clone())
        merged.morph_normals.append(merge_attributes(attributes))
    for target in range(len(first.morph_colors)):
        var attributes = List[BufferAttribute]()
        for part in range(len(geometries)):  # pragma: no branch
            attributes.append(geometries[part].morph_colors[target].clone())
        merged.morph_colors.append(merge_attributes(attributes))
    merged.morph_names = first.morph_names.copy()
    merged.morph_relative = first.morph_relative
    merged.set_index(index^)
    return merged^


struct _VertexKey(Copyable, Equatable, Hashable, Movable):
    """Quantized attribute integers for one vertex slot in `merge_vertices`."""

    var words: List[Int]

    def __init__(out self, var words: List[Int]):
        self.words = words^

    def __eq__(self, other: Self) -> Bool:
        if len(self.words) != len(other.words):
            return False
        for index in range(len(self.words)):  # pragma: no branch
            if self.words[index] != other.words[index]:
                return False
        return True

    def __hash__[H: Hasher](self, mut hasher: H):
        for index in range(len(self.words)):  # pragma: no branch
            self.words[index].__hash__(hasher)


@fieldwise_init
struct _CreasePoint(Copyable, Equatable, Hashable, ImplicitlyCopyable, Movable):
    """Quantized 3D position key for `to_creased_normals`."""

    var x: Int
    var y: Int
    var z: Int

    def __eq__(self, other: Self) -> Bool:
        if self.x != other.x:
            return False
        if self.y != other.y:
            return False
        return self.z == other.z

    def __hash__[H: Hasher](self, mut hasher: H):
        self.x.__hash__(hasher)
        self.y.__hash__(hasher)
        self.z.__hash__(hasher)


def merge_vertices(
    geometry: BufferGeometry, tolerance: Float64 = DEFAULT_TOLERANCE
) raises -> BufferGeometry:
    """Return a geometry with the vertices that agree on every attribute
    welded into one, three.js's `mergeVertices`.

    Every number of every attribute is scaled by one over the tolerance,
    moved by half a step and truncated, and a vertex whose numbers all
    give the same keys as an earlier vertex's is that vertex. Positions,
    normals, texture coordinates and colors all count, so two corners of a
    cube that share a place but not a normal stay apart. The morph targets
    are carried along and do not count, as in three.js.

    The result is indexed, and holds each kept vertex once, in the order
    the vertices are first met. The groups, draw range, name, user data,
    type, parameters and stored shapes are kept as they are.

    Args:
        geometry: The geometry to weld, which must carry positions.
        tolerance: The step each number is rounded to. The same step is
            used for every attribute, in its own units; see
            `DEFAULT_TOLERANCE`. Zero is raised to `EPSILON`, as in
            three.js.

    Returns:
        The welded geometry.

    Raises:
        Error: If the tolerance is negative or not finite, if the geometry
            is instanced or has no positions, or if an index entry points past an
            attribute's last item.
    """
    require_non_negative_finite(
        Float64(tolerance),
        "A weld tolerance must be a finite number, zero or more",
    )
    if geometry.instanced:
        raise Error("An instanced geometry is not welded")
    var step = max(tolerance, EPSILON)
    # three.js's arithmetic, step for step, so the keys round as its do.
    var multiplier = 10.0 ** log10(1.0 / step)
    var additive = step * 0.5 * multiplier
    var count = geometry.stream_length()
    var stride = 0
    # `stream_length` raised above when `geometry` carries no positions.
    for name in range(geometry.attribute_count()):  # pragma: no branch
        stride += geometry.values[name].item_size
    var seen = Dict[_VertexKey, Int]()
    var kept = List[Int]()
    var index = List[Int](capacity=count)
    for slot in range(count):
        var vertex = geometry.vertex_at(slot)
        var words = List[Int](capacity=stride)
        # `vertex_at` needs positions, so there is an attribute at least.
        for name in range(geometry.attribute_count()):  # pragma: no branch
            ref attribute = geometry.values[name]
            # An item size is positive: `BufferAttribute` refuses others.
            for offset in range(attribute.item_size):  # pragma: no branch
                var number = Float64(attribute.component(vertex, offset))
                # Not a number is a key of its own, as in three.js since
                # r188, and not zero's.
                words.append(
                    Int.min if isnan(number) else truncated(
                        number * multiplier + additive
                    )
                )
        var key = _VertexKey(words^)
        var found = seen.find(key)
        if found:
            index.append(found.value())
        else:
            seen[key^] = len(kept)
            index.append(len(kept))
            kept.append(vertex)
    var welded = BufferGeometry()
    # `stream_length` needs positions, so there is an attribute at least.
    for name in range(geometry.attribute_count()):  # pragma: no branch
        welded.set_attribute(
            geometry.names[name], geometry.values[name].gather(kept)
        )
    geometry.gather_morphs_into(welded, kept)
    welded.groups = geometry.groups.copy()
    # Welding preserves the triangle stream's slots. Keep its draw range
    # and metadata, as three.js's geometry.clone() does, without copying
    # the source vertex arrays before replacing them with gathered ones.
    welded.instance_count = geometry.instance_count
    welded.name = geometry.name
    welded.user_data = geometry.user_data.copy()
    welded.draw_range = geometry.draw_range
    welded.kind = geometry.kind
    welded.parameters = geometry.parameters.copy()
    welded.shapes = geometry.shapes.copy()
    welded.set_index(index^)
    return welded^


comptime _Vector = SIMD[DType.float64, 4]


def _unit(v: _Vector) -> _Vector:
    """Return three.js's `Vector3.normalize`: the vector times one over its
    length, or the vector itself when its length is zero."""
    var length = sqrt(rounded_dot3(v[0], v[1], v[2], v[0], v[1], v[2]))
    return v * (1 / (length if length != 0 else 1))


def _crease_normal(a: Vector3, b: Vector3, c: Vector3) -> _Vector:
    """Return a face's unit normal as `toCreasedNormals` makes it: the
    cross product of `c - b` and `a - b`, in doubles, each product rounded,
    made unit length. A face with no area has a zero normal."""
    var cb = _Vector(
        Float64(c.x) - Float64(b.x),
        Float64(c.y) - Float64(b.y),
        Float64(c.z) - Float64(b.z),
        0,
    )
    var ab = _Vector(
        Float64(a.x) - Float64(b.x),
        Float64(a.y) - Float64(b.y),
        Float64(a.z) - Float64(b.z),
        0,
    )
    return _unit(
        _Vector(
            rounded_product(cb[1], ab[2]) - rounded_product(cb[2], ab[1]),
            rounded_product(cb[2], ab[0]) - rounded_product(cb[0], ab[2]),
            rounded_product(cb[0], ab[1]) - rounded_product(cb[1], ab[0]),
            0,
        )
    )


def _crease_point(point: Vector3, multiplier: Float64) -> _CreasePoint:
    """Return the integer position key for `to_creased_normals`."""
    return _CreasePoint(
        truncated(Float64(point.x) * multiplier),
        truncated(Float64(point.y) * multiplier),
        truncated(Float64(point.z) * multiplier),
    )


def to_creased_normals(
    geometry: BufferGeometry,
    crease_angle: Angle64 = DEFAULT_CREASE,
    tolerance: Float64 = DEFAULT_TOLERANCE,
) raises -> BufferGeometry:
    """Return a geometry with normals smooth across gentle edges and sharp
    across creases, three.js's `toCreasedNormals`.

    The geometry is made non-indexed first, so every triangle owns its
    three corners. Each corner's normal is then the sum of the normals of
    the triangles that meet at its position and turn from its own triangle
    by less than the crease angle, made unit length. A cube keeps its flat
    faces; a sphere shades smoothly; a cylinder does both.

    Positions are matched by key, not by distance. The key is each number
    over the tolerance, truncated: see `CREASE_HASH`.
    The angle, its cosine and the normals are in doubles, as in three.js.
    Each normal is rounded to `Float32` once, when it is stored. So two
    faces that turn by about the crease angle are joined or kept apart as
    three.js does it.

    three.js changes a geometry without an index in place and returns it.
    This leaves the geometry given alone and returns a new one.

    Args:
        geometry: The surface, which must carry positions.
        crease_angle: The turn at and past which an edge is a crease.
            `DEFAULT_CREASE`, sixty degrees, unless said otherwise, as
            three.js defaults it.
        tolerance: How close two positions are to be one, in meters, about.
            One ten thousandth, as three.js takes since r188. Zero is
            raised to `EPSILON`.

    Returns:
        A geometry without an index, with a `normal` for every corner.

    Raises:
        Error: If the angle or the tolerance is negative or not finite, if
            the geometry has
            no positions or they hold fewer than three numbers a vertex, or
            if an index entry points past an attribute's last item.
    """
    require_non_negative_finite(
        crease_angle.value,
        "A crease angle must be a finite angle, zero or more",
    )
    require_non_negative_finite(
        tolerance, "A crease tolerance must be a finite number, zero or more"
    )
    var multiplier = CREASE_HASH / max(tolerance, EPSILON)
    var crease = cos(crease_angle.value)
    var result = geometry.to_non_indexed()
    var count = result.vertex_count()
    var faces = count // 3
    var normals = List[_Vector](capacity=faces)
    var keys = List[_CreasePoint](capacity=faces * 3)
    var sharing = Dict[_CreasePoint, List[Int]]()
    ref positions = result.attribute_view(String(POSITION))
    for face in range(faces):
        var a = positions.vector3(face * 3)
        var b = positions.vector3(face * 3 + 1)
        var c = positions.vector3(face * 3 + 2)
        # three.js's order: from the second corner to the third, crossed
        # with from the second to the first.
        var normal = _crease_normal(a, b, c)
        normals.append(normal)
        for corner in [a, b, c]:  # pragma: no branch
            var key = _crease_point(corner, multiplier)
            if key not in sharing:
                sharing[key] = List[Int]()
            sharing[key].append(face)
            keys.append(key)
    # A vertex past the last whole triangle keeps a zero normal, as in
    # three.js.
    var data = List[Float32](length=count * 3, fill=0.0)
    for face in range(faces):
        var own = normals[face]
        for corner in range(3):  # pragma: no branch
            var vertex = face * 3 + corner
            var sum = _Vector(0)
            ref others = sharing[keys[vertex]]
            # The corner's own face is in the list, so it is never empty.
            for other in range(len(others)):  # pragma: no branch
                var normal = normals[others[other]]
                var turn = rounded_dot3(
                    own[0], own[1], own[2], normal[0], normal[1], normal[2]
                )
                if turn > crease:
                    sum += normal
            sum = _unit(sum)
            data[vertex * 3] = Float32(sum[0])
            data[vertex * 3 + 1] = Float32(sum[1])
            data[vertex * 3 + 2] = Float32(sum[2])
    result.set_attribute(String(NORMAL), BufferAttribute(data^, 3))
    return result^


def to_creased_normals(
    geometry: BufferGeometry,
    crease_angle: Angle,
    tolerance: Float64 = DEFAULT_TOLERANCE,
) raises -> BufferGeometry:
    """Return a geometry with normals smooth across gentle edges and sharp
    across creases, for a crease angle in `Float32`.

    The angle is widened to a double, which is exact, and the work is the
    work of the `Angle64` form.

    Args:
        geometry: The surface, which must carry positions.
        crease_angle: The turn at and past which an edge is a crease.
        tolerance: How close two positions are to be one.

    Returns:
        A geometry without an index, with a `normal` for every corner.

    Raises:
        Error: As the `Angle64` form raises.
    """
    return to_creased_normals(
        geometry, crease_angle.cast[DType.float64](), tolerance
    )
