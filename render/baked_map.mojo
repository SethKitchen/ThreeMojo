# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The last two steps of a baked map, such as a light map: three.js r188's
`SeamStitchGenerator` and `GutterFillGenerator`.

A baked map holds one chart of texels for each piece of the surface. See
`core.unwrap_uvs`. Two faults show when such a map is filtered:

- **Seams.** Where a smooth surface is cut into two charts, the two sides of
  the cut read different texels, and a line shows. `SeamStitch.generate`
  changes the texels at each cut until the two sides agree.
- **Gutters.** A filter reads past the border of a chart, and a mip level
  averages whole blocks. An empty gutter then shows as a dark outline.
  `gutter_fill` fills every texel outside the charts from the nearest ones.

Stitch first, then fill.

## The maps

A map is a `render.float_image.FloatImage`. Its first row is `v = 0`, which
is what a texture reads with `flip_y` off. A texel with an alpha above zero
is covered by a chart.

## What differs from three.js

three.js runs both steps as compute passes on a WebGPU device. This port
runs the same arithmetic on the host, in `Float32`. three.js holds the
levels of the gutter fill as half floats, so its filled texels can differ in
the fourth digit.
"""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import NORMAL, POSITION, UV, UV1
from core.object3d import NO_PARENT, NodeId
from core.scene import Scene
from core.unwrap_uvs import carried_point
from math.bounds import Box3
from math.matrix3 import Matrix3
from math.vector3 import Vector3
from render.float_image import FloatImage
from render.texture import UV_CHANNEL_0, UV_CHANNEL_1, UvChannel
from render.texture import require_uv_channel
from std.math import ceil, floor, hypot

# The least cosine between the normals of the two sides of a seam. A sharper
# edge is not stitched. It is about 26 degrees.
comptime SEAM_NORMAL_THRESHOLD = Float32(0.9)
# How many constraints each texel of a seam's length gets.
comptime _SAMPLES_PER_TEXEL = 2
# How strongly a covered texel keeps its value, against the seams.
comptime _COVERED_WEIGHT = Float32(0.02)
# How strongly a texel outside the charts keeps its value.
comptime _PADDING_WEIGHT = Float32(0.002)
# The size of a step of the solver.
comptime _DAMPING = Float32(0.8)

comptime _Texel = SIMD[DType.float32, 4]
comptime _Key = SIMD[DType.int64, 4]


@fieldwise_init
struct SeamEdge(ImplicitlyCopyable):
    """One edge of the surface that lies at two places of the atlas. `a` and
    `b` are its ends on the first side, and `c` and `d` the same two ends on
    the second."""

    var a: SIMD[DType.float32, 2]
    var b: SIMD[DType.float32, 2]
    var c: SIMD[DType.float32, 2]
    var d: SIMD[DType.float32, 2]


@fieldwise_init
struct _Part(Copyable, Movable):
    """One mesh of the atlas: its geometry's vertices as world places."""

    var mesh: Int
    var welds: List[Int]
    # One world normal a vertex, or none.
    var normals: List[Vector3]


@fieldwise_init
struct _HalfEdge(ImplicitlyCopyable):
    """One side of a triangle: the part it is in, and its two vertices."""

    var part: Int
    var a: Int
    var b: Int


def _channel_name(channel: UvChannel) -> String:
    """Return the attribute a channel reads."""
    return UV if channel == UV_CHANNEL_0 else UV1


def _place(uv: BufferAttribute, vertex: Int) raises -> SIMD[DType.float32, 2]:
    """Return one vertex's coordinates."""
    return SIMD[DType.float32, 2](
        uv.component(vertex, 0), uv.component(vertex, 1)
    )


def find_seams(
    scene: Scene,
    assets: Assets,
    root: NodeId = NO_PARENT,
    channel: UvChannel = UV_CHANNEL_1,
) raises -> List[SeamEdge]:
    """Return the edges where a smooth surface is cut in the atlas,
    three.js's `findSeams`.

    An edge is a seam when two triangles share it in world space, their
    normals are near at both ends, and it has other coordinates on each
    side. Meshes that touch are one surface. A mesh without the coordinates
    is left out, and so are instanced and skinned meshes.

    Args:
        scene: The scene, updated.
        assets: Where the geometries are.
        root: The node to start from, or `NO_PARENT` for the whole scene.
        channel: Which coordinates the atlas uses.

    Returns:
        The seams, in the order that the triangles meet them.

    Raises:
        Error: If the channel is not a channel, the scene is stale, a
            geometry is missing or has no positions, or a mesh with normals
            is flat along an axis.
    """
    require_uv_channel(channel)
    var name = _channel_name(channel)
    var which = List[Int]()
    var bounds = Box3.empty()
    for node in scene.traverse(root):
        for at in range(len(scene.meshes)):
            if scene.meshes[at].node != node:
                continue
            ref geometry = assets.geometries.get(scene.meshes[at].geometry)
            if not geometry.has_attribute(name):
                continue
            var box = geometry.bounding_box()
            box.apply_matrix4(scene.world_matrix(node))
            bounds.union(box)
            which.append(at)

    # Places are welded within a millionth of the size of the scene.
    var size = bounds.size()
    var tolerance = max(Float64(max(max(size.x, size.y), size.z)), 1e-6) * 1e-6
    var unique = Dict[_Key, Int]()
    var parts = List[_Part](capacity=len(which))
    for mesh in which:
        ref geometry = assets.geometries.get(scene.meshes[mesh].geometry)
        ref positions = geometry.attribute_view(POSITION)
        var world = scene.world_matrix(scene.meshes[mesh].node)
        var part = _Part(mesh, List[Int](), List[Vector3]())
        # A geometry with a box has one vertex at least.
        for vertex in range(positions.count()):  # pragma: no branch
            var rest = positions.vector3(vertex)
            var place = carried_point(
                world,
                SIMD[DType.float64, 4](
                    Float64(rest.x), Float64(rest.y), Float64(rest.z), 0
                ),
            )
            var key = floor(place / tolerance + 0.5).cast[DType.int64]()
            key[3] = 0
            part.welds.append(unique.setdefault(key, len(unique)))
        if geometry.has_attribute(NORMAL):
            ref normals = geometry.attribute_view(NORMAL)
            var turned = Matrix3.normal_matrix(world)
            for vertex in range(normals.count()):  # pragma: no branch
                var normal = normals.vector3(vertex)
                normal.apply_normal_matrix(turned)
                part.normals.append(normal)
        parts.append(part^)

    var places = Dict[_Key, Int]()
    var edges = List[List[_HalfEdge]]()
    for at in range(len(parts)):
        ref geometry = assets.geometries.get(
            scene.meshes[parts[at].mesh].geometry
        )
        ref uv = geometry.attribute_view(name)
        for triangle in range(geometry.triangle_count()):
            var a = geometry.corner_index(triangle, 0)
            var b = geometry.corner_index(triangle, 1)
            var c = geometry.corner_index(triangle, 2)
            # A triangle with no area in the atlas, such as one that
            # `unwrap_uvs` left out, has no sides there.
            var first = _place(uv, b) - _place(uv, a)
            var second = _place(uv, c) - _place(uv, a)
            if abs(first[0] * second[1] - first[1] * second[0]) < 1e-12:
                continue
            var corners: List[Int] = [a, b, c, a]
            for side in range(3):  # pragma: no branch
                var start = parts[at].welds[corners[side]]
                var end = parts[at].welds[corners[side + 1]]
                if start == end:
                    continue
                var key = _Key(
                    Int64(min(start, end)), Int64(max(start, end)), 0, 0
                )
                var edge = places.setdefault(key, len(edges))
                if edge == len(edges):
                    edges.append(List[_HalfEdge]())
                edges[edge].append(
                    _HalfEdge(at, corners[side], corners[side + 1])
                )

    var seams = List[SeamEdge]()
    for edge in edges:
        if len(edge) != 2:
            continue
        ref one = parts[edge[0].part]
        ref two = parts[edge[1].part]
        var a = edge[0].a
        var b = edge[0].b
        var c = edge[1].a
        var d = edge[1].b
        if two.welds[c] != one.welds[a]:
            swap(c, d)
        ref near = assets.geometries.get(scene.meshes[one.mesh].geometry)
        ref far = assets.geometries.get(scene.meshes[two.mesh].geometry)
        ref near_uv = near.attribute_view(name)
        ref far_uv = far.attribute_view(name)
        var seam = SeamEdge(
            _place(near_uv, a),
            _place(near_uv, b),
            _place(far_uv, c),
            _place(far_uv, d),
        )
        if seam.a == seam.c and seam.b == seam.d:
            continue
        if len(one.normals) > 0 and len(two.normals) > 0:
            if (
                one.normals[a].dot(two.normals[c]) < SEAM_NORMAL_THRESHOLD
                or one.normals[b].dot(two.normals[d]) < SEAM_NORMAL_THRESHOLD
            ):
                continue
        seams.append(seam)
    return seams^


@fieldwise_init
struct _Tap(ImplicitlyCopyable):
    """One filtered sample of the map: its four texels as unknowns, -1 for a
    texel past the edge, and how much of each it takes."""

    var unknowns: SIMD[DType.int64, 4]
    var weights: _Texel


@fieldwise_init
struct _Sample(ImplicitlyCopyable):
    """One place on a seam, as the two sides sample it, and the length of
    seam it stands for, in texels."""

    var one: _Tap
    var two: _Tap
    var weight: Float32


struct _System(Movable):
    """The texels around the seams, and the samples that tie them."""

    var samples: List[_Sample]
    # The place of each unknown texel, `y * width + x`.
    var texels: List[Int]
    # The samples that read each unknown, as `sample * 8 + corner`. The
    # corners of the second side start at four.
    var entries: List[List[Int]]

    def __init__(out self, seams: List[SeamEdge], width: Int, height: Int):
        """Sample the seams of a map of one size, three.js's
        `createSystem`."""
        self.samples = List[_Sample]()
        self.texels = List[Int]()
        self.entries = List[List[Int]]()
        var unknowns = Dict[Int, Int]()
        var size = SIMD[DType.float64, 2](Float64(width), Float64(height))
        for seam in seams:
            var a = seam.a.cast[DType.float64]()
            var c = seam.c.cast[DType.float64]()
            var first = seam.b.cast[DType.float64]() - a
            var second = seam.d.cast[DType.float64]() - c
            var length = max(
                hypot(first[0] * size[0], first[1] * size[1]),
                hypot(second[0] * size[0], second[1] * size[1]),
            )
            var count = max(1, Int(ceil(length * _SAMPLES_PER_TEXEL)))
            # `count` is one or more.
            for at in range(count):  # pragma: no branch
                var t = (Float64(at) + 0.5) / Float64(count)
                var one = self._tap(
                    unknowns, (a + first * t) * size - 0.5, width, height, 0
                )
                var two = self._tap(
                    unknowns, (c + second * t) * size - 0.5, width, height, 4
                )
                self.samples.append(
                    _Sample(one, two, Float32(length / Float64(count)))
                )

    def _tap(
        mut self,
        mut unknowns: Dict[Int, Int],
        place: SIMD[DType.float64, 2],
        width: Int,
        height: Int,
        corner: Int,
    ) -> _Tap:
        """Return the filtered sample at a place, and note which unknowns it
        reads."""
        var base = floor(place)
        var part = (place - base).cast[DType.float32]()
        var tap = _Tap(SIMD[DType.int64, 4](-1), _Texel(0))
        # A filtered sample reads four texels.
        for at in range(4):  # pragma: no branch
            var right = at % 2 == 1
            var down = at >= 2
            tap.weights[at] = (part[0] if right else 1 - part[0]) * (
                part[1] if down else 1 - part[1]
            )
            var x = Int(base[0]) + (1 if right else 0)
            var y = Int(base[1]) + (1 if down else 0)
            if x < 0 or y < 0 or x >= width or y >= height:
                continue
            var texel = y * width + x
            var unknown = unknowns.setdefault(texel, len(self.texels))
            if unknown == len(self.texels):
                self.texels.append(texel)
                self.entries.append(List[Int]())
            tap.unknowns[at] = Int64(unknown)
            self.entries[unknown].append(len(self.samples) * 8 + corner + at)
        return tap


def _filtered(values: List[_Texel], tap: _Tap) -> _Texel:
    """Return a filtered sample of the unknowns."""
    var sum = _Texel(0)
    # A filtered sample reads four texels.
    for at in range(4):  # pragma: no branch
        var unknown = Int(tap.unknowns[at])
        if unknown >= 0:
            sum += values[unknown] * tap.weights[at]
    return sum


struct SeamStitch(Movable):
    """Stitches the seams of a baked map, three.js's
    `SeamStitchGenerator`.

    It solves a least squares problem for the texels at the seams. The
    samples on both sides of a seam become equal, while each texel changes
    as little as it can. A texel outside the charts changes more freely than
    a covered one. No texel leaves the range that its seams sample.
    """

    # The seams of the atlas. One set serves every map of the atlas.
    var seams: List[SeamEdge]
    # How many steps the solver takes.
    var iterations: Int

    def __init__(out self, var seams: List[SeamEdge], iterations: Int = 64):
        """Keep the seams of an atlas, three.js's `setGeometry`.

        Args:
            seams: What `find_seams` returned.
            iterations: How many steps the solver takes.
        """
        self.seams = seams^
        self.iterations = iterations

    def generate(self, source: FloatImage) raises -> FloatImage:
        """Return a map with its seams stitched, three.js's `generate`.

        Args:
            source: The map. An alpha above zero marks a covered texel.

        Returns:
            The stitched map. Its alpha is one at the covered and the
            stitched texels, and zero at the others, which is what
            `gutter_fill` reads.

        Raises:
            Error: If the map has no texels, or its pixels are not four
                floats for each texel.
        """
        _require_map(source)
        var system = _System(self.seams, source.width, source.height)
        var count = len(system.texels)
        var initial = List[_Texel](capacity=count)
        var values = List[_Texel](capacity=count)
        for unknown in range(count):
            var texel = _texel(source, system.texels[unknown])
            texel[3] = _COVERED_WEIGHT if texel[3] > 0 else _PADDING_WEIGHT
            initial.append(texel)
            values.append(texel)
        # Seams that pull a texel two ways, such as where charts meet, must
        # not push it past what they sample.
        var low = List[_Texel](length=count, fill=_Texel(1e30))
        var high = List[_Texel](length=count, fill=_Texel(0))
        for unknown in range(count):
            # Some sample reads each unknown.
            for entry in system.entries[unknown]:  # pragma: no branch
                ref sample = system.samples[entry // 8]
                var a = _filtered(initial, sample.one)
                var b = _filtered(initial, sample.two)
                low[unknown] = min(low[unknown], min(a, b))
                high[unknown] = max(high[unknown], max(a, b))

        var residuals = List[_Texel](length=len(system.samples), fill=_Texel(0))
        for _ in range(self.iterations):
            for at in range(len(system.samples)):
                ref sample = system.samples[at]
                residuals[at] = (
                    _filtered(values, sample.one)
                    - _filtered(values, sample.two)
                ) * sample.weight
            for unknown in range(count):
                var value = values[unknown]
                var keep = initial[unknown][3]
                var gradient = (value - initial[unknown]) * keep
                var diagonal = keep
                for entry in system.entries[unknown]:  # pragma: no branch
                    ref sample = system.samples[entry // 8]
                    var corner = entry % 8
                    var part = (
                        sample.one.weights[corner] if corner
                        < 4 else -sample.two.weights[corner - 4]
                    )
                    gradient += residuals[entry // 8] * part
                    diagonal += abs(part) * sample.weight * 2
                var moved = value - gradient * _DAMPING / diagonal
                moved = max(low[unknown], min(high[unknown], moved))
                moved[3] = keep
                values[unknown] = moved

        var pixels = List[Float32](capacity=len(source.pixels))
        # `_require_map` refuses a map with no texels.
        for at in range(source.width * source.height):  # pragma: no branch
            var texel = _texel(source, at)
            texel[3] = 1 if texel[3] > 0 else 0
            for channel in range(4):  # pragma: no branch
                pixels.append(texel[channel])
        for unknown in range(count):
            var start = system.texels[unknown] * 4
            for channel in range(3):  # pragma: no branch
                pixels[start + channel] = values[unknown][channel]
            pixels[start + 3] = 1
        return FloatImage(source.width, source.height, pixels^)


def _require_map(source: FloatImage) raises:
    """Refuse a map with no texels, or with pixels missing."""
    if source.width < 1 or source.height < 1:
        raise Error("A baked map must have texels")
    if len(source.pixels) != source.width * source.height * 4:
        raise Error("A baked map must have four floats for each texel")


def _texel(source: FloatImage, at: Int) -> _Texel:
    """Return one texel by its place."""
    return _Texel(
        source.pixels[at * 4],
        source.pixels[at * 4 + 1],
        source.pixels[at * 4 + 2],
        source.pixels[at * 4 + 3],
    )


struct _Level(Copyable, Movable):
    """One level of the gutter fill. An alpha of one marks a texel that some
    chart covers."""

    var width: Int
    var height: Int
    var texels: List[_Texel]

    def __init__(out self, width: Int, height: Int):
        """Start an empty level."""
        self.width = width
        self.height = height
        self.texels = List[_Texel](capacity=width * height)

    def at(self, x: Int, y: Int) -> _Texel:
        """Return a texel, or zeros past the edge."""
        if x >= self.width or y >= self.height:
            return _Texel(0)
        return self.texels[y * self.width + x]

    def pushed(self, width: Int, height: Int) -> Self:
        """Return a coarser level: each texel is the average of the covered
        texels it spans, two by two, or up to three by three after an odd
        size."""
        var out = Self(width, height)
        var odd = self.width != width * 2 or self.height != height * 2
        # A level is one texel or more.
        for y in range(height):  # pragma: no branch
            var top = y * self.height // height
            var bottom = (y + 1) * self.height // height
            for x in range(width):  # pragma: no branch
                var left = x * self.width // width
                var right = (x + 1) * self.width // width
                var sum = _Texel(0)
                for down in range(3 if odd else 2):  # pragma: no branch
                    for along in range(3 if odd else 2):  # pragma: no branch
                        if (down == 2 or along == 2) and (
                            left + along >= right or top + down >= bottom
                        ):
                            continue
                        sum += self.at(left + along, top + down)
                if sum[3] > 0:
                    sum = sum / sum[3]
                out.texels.append(sum)
        return out^

    def sample(self, u: Float32, v: Float32) -> _Texel:
        """Return a filtered sample, held at the edges."""
        var x = u * Float32(self.width) - 0.5
        var y = v * Float32(self.height) - 0.5
        var left = Int(floor(x))
        var top = Int(floor(y))
        var along = x - floor(x)
        var down = y - floor(y)
        var right = min(left + 1, self.width - 1)
        var bottom = min(top + 1, self.height - 1)
        left = max(left, 0)
        top = max(top, 0)
        var above = self.at(left, top) * (1 - along) + (
            self.at(right, top) * along
        )
        var below = self.at(left, bottom) * (1 - along) + (
            self.at(right, bottom) * along
        )
        return above * (1 - down) + below * down

    def fill(mut self, below: Self):
        """Fill the texels that no chart covers from the coarser level."""
        for y in range(self.height):  # pragma: no branch
            for x in range(self.width):  # pragma: no branch
                var slot = y * self.width + x
                if self.texels[slot][3] > 0:
                    continue
                var filled = below.sample(
                    (Float32(x) + 0.5) / Float32(self.width),
                    (Float32(y) + 0.5) / Float32(self.height),
                )
                filled[3] = 0
                self.texels[slot] = filled


def gutter_fill(source: FloatImage) raises -> FloatImage:
    """Return a map with every texel outside its charts filled from the
    nearest charts, three.js's `GutterFillGenerator.generate`.

    The map is halved down to one texel, which averages the covered texels.
    Then each level fills its empty texels from the coarser one.

    Args:
        source: The map. An alpha above zero marks a covered texel.

    Returns:
        The filled map. A covered texel keeps its value and its alpha. A
        filled texel has an alpha of zero. A map with no covered texels
        becomes black.

    Raises:
        Error: If the map has no texels, or its pixels are not four floats
            for each texel.
    """
    _require_map(source)
    var count = 1
    while (2 << count) <= max(source.width, source.height):
        count += 1
    var base = _Level(source.width, source.height)
    for at in range(source.width * source.height):  # pragma: no branch
        var texel = _texel(source, at)
        var covered = texel[3] > 0
        texel[3] = 1
        base.texels.append(texel if covered else _Texel(0))
    # From the finest level to one texel.
    var levels = List[_Level](capacity=count + 1)
    levels.append(base^)
    for step in range(1, count + 1):  # pragma: no branch
        levels.append(
            levels[step - 1].pushed(
                max(1, source.width >> step), max(1, source.height >> step)
            )
        )
    for step in reversed(range(count)):  # pragma: no branch
        var below = levels[step + 1].copy()
        levels[step].fill(below)
    var pixels = List[Float32](capacity=len(source.pixels))
    for at in range(source.width * source.height):  # pragma: no branch
        var texel = levels[0].texels[at]
        if texel[3] > 0:
            texel = _texel(source, at)
        for channel in range(4):  # pragma: no branch
            pixels.append(texel[channel])
    return FloatImage(source.width, source.height, pixels^)
