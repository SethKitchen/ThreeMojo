# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A capsule, from three.js `src/geometries/CapsuleGeometry.js`.

A cylinder with a hemisphere on each end, standing on the y axis. Its
profile runs from the bottom pole up a quarter circle, up the straight
side, and in along a quarter circle to the top pole. The vertices are
rows of that profile, bottom to top, one vertex per step around and one
more for the seam, as three.js's builder lays them out.

The arithmetic is three.js's, in doubles. The sweep starts at -x, and a
pole's vertices take a half-step `u`, as three.js's do. A normal points
along the radius of whichever cap a point is on, and straight out on the
side. `v` is the distance along the profile, over its whole length. A
capsule of no length keeps its two rims and the side between them, which
has no height.

## Input validation difference

The radius and the length must be finite before vertices are generated.
NaN and either infinity raise an error. This differs from the unchecked
three.js r186 input path. Finite supported inputs keep their existing
behavior. A length of zero stays a sphere.
"""

from core.buffer_geometry import BufferGeometry, CAPSULE_GEOMETRY
from geometries.surface import (
    indexed_surface,
    record_kind,
    record_shaft_segments,
    require_grid_cells,
    require_positive_radius,
    require_three_segments,
)
from math.curve_checks import require_at_least_one
from math.finite import require_finite
from math.utils import clamp
from math.norm import squared_length3
from std.math import cos, pi, sin, sqrt
from units.si import Length, METER


def capsule(
    radius: Length,
    length: Length,
    cap_segments: Int = 4,
    radial_segments: Int = 8,
    height_segments: Int = 1,
) raises -> BufferGeometry:
    """Return a capsule standing on the y axis, centered on the origin,
    three.js's `CapsuleGeometry`.

    Args:
        radius: The radius of the side and of both caps.
        length: How long the straight side is, between the caps, three.js's
            `height`. Zero makes a sphere.
        cap_segments: How many rows of cells each cap has, from its rim to
            its pole; at least one.
        radial_segments: How many cells around; at least three.
        height_segments: How many rows of cells the side has; at least one.

    Returns:
        A geometry with `position`, `normal` and `uv` attributes and an
        index buffer, wound counter-clockwise seen from outside. Vertices
        run in rows from the bottom pole to the top, `radial_segments + 1`
        to a row.

    Raises:
        Error: If the radius is not finite or not positive, the length is
            not finite or is negative, any segment count is too small, or
            the grid has more than 16777216 cells.
    """
    require_positive_radius(radius.value, "capsule")
    require_finite(Float64(length.value), "A capsule needs a finite length")
    # `not (x >= 0)`, not `x < 0`: NaN compares false both ways, so the
    # < form would let it through.
    if not (length.value >= 0):
        raise Error("A capsule's length cannot be negative")
    require_at_least_one(
        cap_segments, "A capsule needs at least one segment on each cap"
    )
    require_three_segments(
        radial_segments, "A capsule needs at least three segments around"
    )
    require_at_least_one(
        height_segments, "A capsule needs at least one segment up its side"
    )
    # `2 * cap + height` is the row count. A cap of `Int.max` wraps it,
    # and the walk then does not finish.
    if cap_segments > (Int.max - height_segments) // 2:
        raise Error("A capsule's segment count is larger than this port builds")
    require_grid_cells(
        radial_segments,
        cap_segments * 2 + height_segments,
        "A capsule's segment count is larger than this port builds",
    )

    var r = Float64(radius.to(METER))
    var height = Float64(length.to(METER))
    var half = height / 2
    var cap_arc = (pi / 2) * r
    var total = 2 * cap_arc + height
    var rows = cap_segments * 2 + height_segments
    var per_row = radial_segments + 1

    var data = List[Float32]()
    var normals = List[Float32]()
    var uvs = List[Float32]()
    var index = List[Int]()
    for iy in range(rows + 1):  # pragma: no branch
        var arc: Float64
        var profile_y: Float64
        var profile_radius: Float64
        var normal_y: Float64
        if iy <= cap_segments:
            var progress = Float64(iy) / Float64(cap_segments)
            var angle = (progress * pi) / 2
            profile_y = -half - r * cos(angle)
            profile_radius = r * sin(angle)
            normal_y = -r * cos(angle)
            arc = progress * cap_arc
        elif iy <= cap_segments + height_segments:
            var progress = Float64(iy - cap_segments) / Float64(height_segments)
            profile_y = -half + progress * height
            profile_radius = r
            normal_y = 0
            arc = cap_arc + progress * height
        else:
            var progress = Float64(
                iy - cap_segments - height_segments
            ) / Float64(cap_segments)
            var angle = (progress * pi) / 2
            profile_y = half + r * sin(angle)
            profile_radius = r * cos(angle)
            normal_y = r * sin(angle)
            arc = cap_arc + height + progress * cap_arc
        var v = clamp(arc / total, Float64(0), Float64(1))
        # The poles' vertices sit half a step round, toward the edge
        # their triangles share, as three.js's do since r188.
        var u_offset = Float64(0)
        if iy == 0:
            u_offset = -0.5 / Float64(radial_segments)
        elif iy == rows:
            u_offset = 0.5 / Float64(radial_segments)
        for ix in range(radial_segments + 1):  # pragma: no branch
            var u = Float64(ix) / Float64(radial_segments)
            var theta = u * pi * 2
            var sin_theta = sin(theta)
            var cos_theta = cos(theta)
            var x = -profile_radius * cos_theta
            var z = profile_radius * sin_theta
            data.append(Float32(x))
            data.append(Float32(profile_y))
            data.append(Float32(z))
            # three.js's `normalize`: divided by its length. A normal is
            # never of no length: a pole's points straight along y.
            var scale = 1 / sqrt(squared_length3[DType.float64](x, normal_y, z))
            normals.append(Float32(x * scale))
            normals.append(Float32(normal_y * scale))
            normals.append(Float32(z * scale))
            uvs.append(Float32(u + u_offset))
            uvs.append(Float32(v))
        if iy > 0:
            var previous = (iy - 1) * per_row
            for ix in range(radial_segments):  # pragma: no branch
                var i1 = previous + ix
                var i2 = previous + ix + 1
                var i3 = iy * per_row + ix
                var i4 = iy * per_row + ix + 1
                index.append(i1)
                index.append(i2)
                index.append(i3)
                index.append(i2)
                index.append(i4)
                index.append(i3)

    var geometry = BufferGeometry()
    indexed_surface(geometry, data^, normals^, uvs^, index^)
    record_kind(geometry, CAPSULE_GEOMETRY)
    geometry.parameters.set_meters("radius", radius)
    geometry.parameters.set_meters("height", length)
    geometry.parameters.set_number("capSegments", Float64(cap_segments))
    record_shaft_segments(geometry, radial_segments, height_segments)
    return geometry^
