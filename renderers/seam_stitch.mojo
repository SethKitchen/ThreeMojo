# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Stitches the seams of a baked map: three.js r188's
`examples/jsm/utils/SeamStitchGenerator.js`.

A smooth surface can be cut into two charts of a light map. The filter then
reads other texels on each side of the cut, and the cut shows as a line.
`find_seams` finds the edges where that occurs. `stitch_seams` changes the
texels near them, as little as it can, until both sides read the same.

```mojo
var seams = find_seams(scene, assets, [floor, wall])
var map = fill_gutters(stitch_seams(mapper.texture(), seams))
```

**A seam** is an edge that two triangles share in the world, at two places
of the map, with normals within 26 degrees at both ends. A sharper edge has
other light on each side, so it is left as it is.

**What differs from three.js.** The solver runs on the CPU, not in compute
passes. Corners are joined within 1e-5 of the size of the meshes, and not
1e-6, because a place in the world is a `Float32` here. For the same reason, two
places of the map less than 1e-6 apart are one. three.js leaves out
an instanced mesh. Here it is in another list of the scene, so it cannot be
asked for.
"""

from core.assets import Assets
from core.buffer_geometry import NORMAL, POSITION, UV, UV1
from core.ordinal import require_index_in_count, require_non_negative
from core.scene import Scene
from math.bounds import Box3
from math.matrix3 import Matrix3
from math.vector3 import Vector3
from render.texture import (
    FLOAT_TYPE,
    IGNORED,
    Texture,
    UV_CHANNEL_0,
    UV_CHANNEL_1,
    UvChannel,
    float_texture,
)
from renderers.light_mapper import stream_vertex
from std.math import ceil, floor, sqrt


# The least cosine between the normals of a seam's two sides.
comptime SEAM_NORMALS = Float32(0.9)
# Two sides nearer than this on the map are at one place. The cap of a
# cylinder has such an edge, where the angles zero and one turn meet.
comptime SAME_PLACE = Float32(1e-6)
# How many places are compared for each texel of a seam's length.
comptime SAMPLES_PER_TEXEL = Float64(2)
# How strongly a texel keeps its color against the seams: a covered one, and
# one outside of the charts.
comptime COVERED_WEIGHT = Float32(0.02)
comptime PADDING_WEIGHT = Float32(0.002)
# The part of a Jacobi step that is taken.
comptime DAMPING = Float32(0.8)

comptime Lanes = SIMD[DType.float32, 4]
comptime Place = SIMD[DType.int64, 4]


@fieldwise_init
struct Seam(ImplicitlyCopyable):
    """An edge at two places of a map: from `a` to `b` on one side, and
    from `c` to `d` on the other. `a` and `c` are the same point of the
    surface, and so are `b` and `d`."""

    var ax: Float32
    var ay: Float32
    var bx: Float32
    var by: Float32
    var cx: Float32
    var cy: Float32
    var dx: Float32
    var dy: Float32


@fieldwise_init
struct _End(ImplicitlyCopyable):
    """A triangle's corner: which point of the world it is, where it is on
    the map, and its normal."""

    var point: Int
    var u: Float32
    var v: Float32
    var normal: Vector3


@fieldwise_init
struct _Side(ImplicitlyCopyable):
    """An edge of one triangle."""

    var start: _End
    var end: _End


struct _Edge(Copyable, Movable):
    """An edge of the welded surface, and how many triangles have it."""

    var first: _Side
    var second: _Side
    var count: Int

    def __init__(out self, side: _Side):
        """Hold one side."""
        self.first = side
        self.second = side
        self.count = 1


def find_seams(
    scene: Scene,
    assets: Assets,
    meshes: List[Int],
    channel: UvChannel = UV_CHANNEL_1,
) raises -> List[Seam]:
    """Return the seams of the meshes that share a map: three.js's
    `SeamStitchGenerator.setGeometry`.

    Args:
        scene: The scene. It must be current.
        assets: Where the geometries are.
        meshes: The places of the meshes in `scene.meshes`. A mesh with no
            texture coordinates of the channel is left out.
        channel: The texture coordinates that the map reads.

    Returns:
        The seams, in the order the meshes first show them.

    Raises:
        Error: If a mesh is not in the scene, the channel is not a named
            value, or the scene is stale.
    """
    if not channel.is_valid():
        raise Error("A map's seams need UV_CHANNEL_0 or UV_CHANNEL_1")
    var name = String(UV) if channel == UV_CHANNEL_0 else String(UV1)
    var bounds = Box3.empty()
    var mapped = List[Int]()
    for mesh in meshes:
        require_index_in_count(
            mesh, len(scene.meshes), "A seam's mesh is not in the scene"
        )
        ref worn = scene.meshes[mesh]
        ref geometry = assets.geometries.get(worn.geometry)
        if not geometry.has_attribute(name):
            continue
        mapped.append(mesh)
        var world = scene.world_matrix(worn.node)
        ref positions = geometry.attribute_view(POSITION)
        for vertex in range(positions.count()):
            bounds.expand_by_point(
                world.transform_point(positions.vector3(vertex))
            )
    var span = bounds.max - bounds.min
    var tolerance = (
        Float64(max(span.x, max(span.y, max(span.z, Float32(1e-6))))) * 1e-5
    )
    var points = Dict[Place, Int]()
    var places = Dict[Place, Int]()
    var edges = List[_Edge]()
    for mesh in mapped:
        ref worn = scene.meshes[mesh]
        ref geometry = assets.geometries.get(worn.geometry)
        var world = scene.world_matrix(worn.node)
        var turned = Matrix3.normal_matrix(world)
        ref positions = geometry.attribute_view(POSITION)
        ref uvs = geometry.attribute_view(name)
        var has_normals = geometry.has_attribute(NORMAL)
        var ends = List[_End](capacity=positions.count())
        for vertex in range(positions.count()):
            var at = world.transform_point(positions.vector3(vertex))
            var place = Place(
                Int64(floor(Float64(at.x) / tolerance + 0.5)),
                Int64(floor(Float64(at.y) / tolerance + 0.5)),
                Int64(floor(Float64(at.z) / tolerance + 0.5)),
                0,
            )
            var point = points.setdefault(place, len(points))
            # No normal is zero long, so zero stands for none.
            var normal = Vector3(0, 0, 0)
            if has_normals:
                normal = geometry.attribute_view(NORMAL).vector3(vertex)
                normal.apply_normal_matrix(turned)
            ends.append(
                _End(
                    point,
                    uvs.component(vertex, 0),
                    uvs.component(vertex, 1),
                    normal,
                )
            )
        var slots = positions.count()
        if geometry.is_indexed():
            slots = len(geometry.index)
        for slot in range(0, slots - 2, 3):
            var corners = [
                ends[stream_vertex(geometry, slot)],
                ends[stream_vertex(geometry, slot + 1)],
                ends[stream_vertex(geometry, slot + 2)],
            ]
            var area = Float64(corners[1].u - corners[0].u) * Float64(
                corners[2].v - corners[0].v
            ) - Float64(corners[1].v - corners[0].v) * Float64(
                corners[2].u - corners[0].u
            )
            if not (abs(area) >= 1e-12):
                continue
            for corner in range(3):  # pragma: no branch
                var side = _Side(corners[corner], corners[(corner + 1) % 3])
                var one = side.start.point
                var two = side.end.point
                if one == two:
                    continue
                var key = Place(
                    Int64(min(one, two)), Int64(max(one, two)), 0, 0
                )
                var edge = places.setdefault(key, len(edges))
                if edge == len(edges):
                    edges.append(_Edge(side))
                else:
                    edges[edge].second = side
                    edges[edge].count += 1
    var seams = List[Seam]()
    for edge in edges:
        if edge.count == 2:
            _add_seam(seams, edge.first, edge.second)
    return seams^


def _add_seam(mut seams: List[Seam], one: _Side, other: _Side):
    """Add an edge if its sides are at two places of the map, and its
    normals are near each other."""
    var a = one.start
    var b = one.end
    var c = other.start
    var d = other.end
    if c.point != a.point:
        c = other.end
        d = other.start
    if (
        max(
            max(abs(a.u - c.u), abs(a.v - c.v)),
            max(abs(b.u - d.u), abs(b.v - d.v)),
        )
        < SAME_PLACE
    ):
        return
    if not (_agree(a.normal, c.normal) and _agree(b.normal, d.normal)):
        return
    seams.append(Seam(a.u, a.v, b.u, b.v, c.u, c.v, d.u, d.v))


def _agree(one: Vector3, other: Vector3) -> Bool:
    """Return whether two normals are near each other, or one is not
    there."""
    if one.length() == 0 or other.length() == 0:
        return True
    return one.dot(other) >= SEAM_NORMALS


struct _System(Movable):
    """The texels around the seams, and the places compared: three.js's
    `createSystem`."""

    var width: Int
    var height: Int
    # The place of each unknown texel in the map, and its number.
    var texels: List[Int]
    var numbers: Dict[Int, Int]
    # Eight a place, four for each side: the unknown, or minus one for a
    # texel outside of the map, and its bilinear weight, which is negative
    # on the second side.
    var corners: List[Int]
    var shares: List[Float32]
    # The length of seam each place stands for, in texels.
    var weights: List[Float32]

    def __init__(out self, seams: List[Seam], width: Int, height: Int):
        """Compare places along each seam."""
        self.width = width
        self.height = height
        self.texels = List[Int]()
        self.numbers = Dict[Int, Int]()
        self.corners = List[Int]()
        self.shares = List[Float32]()
        self.weights = List[Float32]()
        for seam in seams:
            var length = max(
                self._length(seam.bx - seam.ax, seam.by - seam.ay),
                self._length(seam.dx - seam.cx, seam.dy - seam.cy),
            )
            var count = max(1, Int(ceil(length * SAMPLES_PER_TEXEL)))
            for step in range(count):  # pragma: no branch
                var t = (Float32(step) + 0.5) / Float32(count)
                self._add(
                    seam.ax + (seam.bx - seam.ax) * t,
                    seam.ay + (seam.by - seam.ay) * t,
                    1,
                )
                self._add(
                    seam.cx + (seam.dx - seam.cx) * t,
                    seam.cy + (seam.dy - seam.cy) * t,
                    -1,
                )
                self.weights.append(Float32(length / Float64(count)))

    def _length(self, u: Float32, v: Float32) -> Float64:
        """Return the length of a way across the map, in texels."""
        var x = Float64(u) * Float64(self.width)
        var y = Float64(v) * Float64(self.height)
        return sqrt(x * x + y * y)

    def _add(mut self, u: Float32, v: Float32, sign: Float32):
        """Add the four texels a filter reads at a place of the map."""
        var x = u * Float32(self.width) - 0.5
        # The rows of a map count down, and `v` counts up.
        var y = (1 - v) * Float32(self.height) - 0.5
        var left = floor(x)
        var top = floor(y)
        for corner in range(4):  # pragma: no branch
            var across = corner & 1
            var down = corner >> 1
            var column = Int(left) + across
            var row = Int(top) + down
            var number = -1
            if (
                column >= 0
                and row >= 0
                and column < self.width
                and row < self.height
            ):
                var texel = row * self.width + column
                number = self.numbers.setdefault(texel, len(self.texels))
                if number == len(self.texels):
                    self.texels.append(texel)
            var share_x = x - left if across == 1 else 1 - (x - left)
            var share_y = y - top if down == 1 else 1 - (y - top)
            self.corners.append(number)
            self.shares.append(share_x * share_y * sign)

    def read(self, values: List[Lanes], place: Int, side: Int) -> Lanes:
        """Return what a filter reads on one side of a place, the second
        side's color with a minus."""
        var sum = Lanes(0)
        for corner in range(4):  # pragma: no branch
            var at = place * 8 + side * 4 + corner
            if self.corners[at] >= 0:
                sum += values[self.corners[at]] * self.shares[at]
        return sum


def stitch_seams(
    map: Texture, seams: List[Seam], iterations: Int = 64
) raises -> Texture:
    """Return a map whose seams read the same on both sides: three.js's
    `SeamStitchGenerator.generate`.

    A damped Jacobi solver makes the difference along the seams small, and
    keeps each texel near its color. A texel stays between the least and
    the most that its seams read before.

    Args:
        map: The map, a float texture. A texel with an alpha above zero is
            covered. Its colors are zero or above. Leave a texel between
            a chart and the map's border: what is outside reads as black.
        seams: The seams, from `find_seams`.
        iterations: The solver's steps.

    Returns:
        A new float texture that reads the same texture coordinates. Its
        alpha is one for a covered or a stitched texel, and zero elsewhere:
        give it to `fill_gutters`.

    Raises:
        Error: If the map is not a float texture, the iterations are
            negative, or a seam is not finite.
    """
    if map.texel_type != FLOAT_TYPE:
        raise Error("A map with seams to stitch must hold floats")
    require_non_negative(iterations, "A stitch's iterations are negative")
    for seam in seams:
        var sum = (
            abs(seam.ax)
            + abs(seam.ay)
            + abs(seam.bx)
            + abs(seam.by)
            + abs(seam.cx)
            + abs(seam.cy)
            + abs(seam.dx)
            + abs(seam.dy)
        )
        # Far outside of the map, a seam has no texel but many places.
        if not (sum < 1024):
            raise Error("A seam must be near its map")
    var system = _System(seams, map.width, map.height)
    var unknowns = len(system.texels)
    var places = len(system.weights)
    var first = List[Lanes](capacity=unknowns)
    var keep = List[Float32](capacity=unknowns)
    for texel in system.texels:
        first.append(
            Lanes(
                map.data[texel * 4],
                map.data[texel * 4 + 1],
                map.data[texel * 4 + 2],
                0,
            )
        )
        var covered = map.data[texel * 4 + 3] > 0
        keep.append(COVERED_WEIGHT if covered else PADDING_WEIGHT)
    # What each texel's places read, and the sum of its weights.
    var low = List[Lanes](length=unknowns, fill=Lanes(1e30))
    var high = List[Lanes](length=unknowns, fill=Lanes(0))
    var diagonal = keep.copy()
    for place in range(places):
        var one = system.read(first, place, 0)
        var other = -system.read(first, place, 1)
        for corner in range(place * 8, place * 8 + 8):  # pragma: no branch
            var number = system.corners[corner]
            if number >= 0:
                low[number] = min(low[number], min(one, other))
                high[number] = max(high[number], max(one, other))
                diagonal[number] += (
                    abs(system.shares[corner]) * system.weights[place] * 2
                )
    var values = first.copy()
    for _ in range(iterations):
        var slope = List[Lanes](capacity=unknowns)
        for number in range(unknowns):
            slope.append((values[number] - first[number]) * keep[number])
        for place in range(places):
            var gap = (
                system.read(values, place, 0) + system.read(values, place, 1)
            ) * system.weights[place]
            for corner in range(place * 8, place * 8 + 8):  # pragma: no branch
                var number = system.corners[corner]
                if number >= 0:
                    slope[number] += gap * system.shares[corner]
        for number in range(unknowns):
            var moved = values[number] - slope[number] * (
                DAMPING / diagonal[number]
            )
            values[number] = min(max(moved, low[number]), high[number])
    var data = List[Float32](capacity=map.width * map.height * 4)
    for texel in range(map.width * map.height):  # pragma: no branch
        data.append(map.data[texel * 4])
        data.append(map.data[texel * 4 + 1])
        data.append(map.data[texel * 4 + 2])
        data.append(Float32(1) if map.data[texel * 4 + 3] > 0 else 0)
    for number in range(unknowns):
        var at = system.texels[number] * 4
        data[at] = values[number][0]
        data[at + 1] = values[number][1]
        data[at + 2] = values[number][2]
        data[at + 3] = 1
    var stitched = float_texture(map.width, map.height, data^, alpha=IGNORED)
    stitched.channel = map.channel
    return stitched^
