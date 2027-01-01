# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Prefiltered, mipmapped radiance environment maps, from three.js
`src/extras/PMREMGenerator.js` and `src/extras/CubeMapGenerator.js`.

A rough surface reflects its environment blurred by its lobe: the rougher,
the wider. Blurring per fragment is far too slow, so three.js blurs once,
ahead of time, for a ladder of roughnesses, and a fragment reads the two
rungs either side of its own and mixes them. That ladder is a PMREM. Its
layout, and how a roughness picks its rungs, is `render.cube_uv`.

`pmrem_from_cube` and `pmrem_from_equirectangular` are three.js's
`fromCubemap` and `fromEquirectangular`. Each returns a `CubeTexture` that
holds the source's six faces, which every reader but a physical surface
still reads, and the prefiltered image in `cube_uv`. Name it as an env map
or as a scene's environment as any cube is named. three.js's `fromScene`
is `renderers.environment.pmrem_from_scene`, which draws six float faces
and hands them to `pmrem_from_faces`.

**The arithmetic is three.js's, run on the host.** The source is copied
into a cube of a power of two texels a side, at least 256, with a chain of
box-filtered mips. The sharpest copy is that cube. Each copy after it is
the source convolved with the GGX lobe of the copy's own roughness,
`lod_to_roughness`, for a view along the normal. The sharp copies draw 256
directions from the lobe and read the mip that matches the solid angle of
each one. The last three copies weigh every texel of a source of sixteen
texels a side instead, because so few samples of a wide lobe leave noise.

**Where this differs from three.js.** The image holds 32-bit floats where
three.js renders half floats, so light keeps more precision. A direction
that leaves the cube through an edge is drawn at the edge's own texel. A
mirror read of a prefiltered cube reads its faces rather than the sharpest
copy, which holds the same image.
"""

from math.finite import require_non_negative_finite
from math.vector3 import Vector3
from render.framebuffer import FloatColor
from render.cube_texture import (
    CubeTexture,
    cube_from_equirectangular,
    equirect_uv,
)
from render.cube_uv import (
    CUBE_UV_LOD_MIN,
    cube_uv_direction,
    cube_uv_face,
    cube_uv_face_uv,
    cube_uv_height,
    cube_uv_width,
)
from render.tasks import TaskGroup
from render.texture import (
    BILINEAR,
    CLAMP,
    CUBE_UV_REFLECTION_MAPPING,
    IGNORED,
    Texture,
    float_texture,
)
from std.math import cos, exp, floor, log, log2, max, min, pi, sin, sqrt
from units.si import Angle, RADIAN

# The least size of the sharpest copy, three.js's `MIN_SIZE`: a smaller
# source is read up to it, so that every PMREM has enough copies.
comptime PMREM_MIN_SIZE = 256
# How many directions a sharp copy draws, three.js's `GGX_SAMPLES`.
comptime GGX_SAMPLES = 256
# How many of the last copies weigh every texel of a small source, and that
# source's size: three.js's `INTEGRATION_LEVELS` and `INTEGRATION_SIZE`.
comptime INTEGRATION_LEVELS = 3
comptime INTEGRATION_SIZE = 16
# How many directions each pass of the first blur reads, three.js's
# `BLUR_SAMPLES`, and the turn from one to the next.
comptime BLUR_SAMPLES = 20
comptime GOLDEN_ANGLE = Float32(2.39996322973)

comptime _Texel = SIMD[DType.float32, 4]
# How many directions of a kernel are read at once.
comptime _LANES = 16
comptime _Lanes = SIMD[DType.float32, _LANES]
comptime _Places = SIMD[DType.int32, _LANES]


def pmrem_lod_max(size: Int, minimum: Int = PMREM_MIN_SIZE) -> Int:
    """Return the base-two logarithm of the sharpest copy's size for a
    source of some size: three.js's `_setSize`, which rounds down to a
    power of two and keeps at least 256.

    Args:
        size: The face size, or a quarter of a panorama's width.
        minimum: The least size of the sharpest copy.

    Returns:
        The logarithm, rounded down. A source past the sizes an integer can
        name is read at sixty-two.
    """
    var least = max(size, minimum)
    var lod = 0
    # `2 << 62` wraps, so a larger shift is not a larger size.
    while lod < 62 and (2 << lod) <= least:
        lod += 1
    return lod


def lod_to_roughness(lod: Int, last: Int) -> Float32:
    """Return the roughness a copy is filtered for: three.js's
    `PMREMGenerator.lodToRoughness`, the inverse of
    `render.cube_uv.roughness_to_mip`.

    Args:
        lod: The copy, zero for the sharpest.
        last: The last copy.

    Returns:
        `1 - sqrt(1 - lod / last)`, and zero when there is one copy.
    """
    if last <= 0:
        return 0
    return 1 - sqrt(1 - Float32(lod) / Float32(last))


struct _CubeLevel(Movable):
    """Six square faces of texels, each with a border of one texel that
    holds its neighbors' texels, so that a bilinear read crosses an edge as
    a cube sampler does."""

    var size: Int
    # The RGBA texels, face after face in `cube_uv_face`'s order, each `size + 2`
    # rows from the bottom up.
    var texels: List[_Texel]

    def __init__(out self, size: Int):
        """Create a level of black texels, `size` a side."""
        self.size = size
        self.texels = List[_Texel](
            length=6 * (size + 2) * (size + 2), fill=_Texel(0)
        )

    def at(self, face: Int, x: Int, y: Int) -> Int:
        """Return where a texel is, `x` and `y` from minus one to
        `size`."""
        var tile = self.size + 2
        return (face * tile + y + 1) * tile + x + 1

    def direction(self, face: Int, x: Float32, y: Float32) -> Vector3:
        """Return the unit direction through a place on a face, in texels
        from its bottom left."""
        var out = cube_uv_direction(
            x / Float32(self.size), y / Float32(self.size), face
        )
        out.normalize()
        return out

    @always_inline
    def read(self, face: Int, u: Float32, v: Float32) -> _Texel:
        """Return the level read at a place on a face, zero to one both
        ways, through a bilinear filter that reaches into the border."""
        var x = u * Float32(self.size) + 0.5
        var y = v * Float32(self.size) + 0.5
        # The border is a texel wide, so both count from zero to `size`.
        var left = Int(x)
        var bottom = Int(y)
        var across = x - Float32(left)
        var up = y - Float32(bottom)
        var tile = self.size + 2
        var at = (face * tile + bottom) * tile + left
        var low = self.texels[at] * (1 - across) + self.texels[at + 1] * across
        var above = at + tile
        var high = (
            self.texels[above] * (1 - across) + self.texels[above + 1] * across
        )
        return low * (1 - up) + high * up

    def sample(self, direction: Vector3) -> _Texel:
        """Return the level read in a direction through a bilinear filter
        that crosses the edges."""
        var face = cube_uv_face(direction)
        var uv = cube_uv_face_uv(direction, face)
        return self.read(face, uv.x, uv.y)

    def fill_borders(mut self):
        """Copy the texels next to each edge into the border, and give each
        corner the mean of the three texels that meet there."""
        var size = self.size
        var last = size - 1
        # Just past an edge, near enough that the row does not change.
        var past = Float32(0.25)
        for face in range(6):  # pragma: no branch
            for step in range(size):  # pragma: no branch
                var along = Float32(step) + 0.5
                var end = Float32(size) + past
                self._copy_from(face, -1, step, -past, along)
                self._copy_from(face, size, step, end, along)
                self._copy_from(face, step, -1, along, -past)
                self._copy_from(face, step, size, along, end)
            for corner in range(4):  # pragma: no branch
                var right = corner % 2 == 1
                var top = corner > 1
                var x = size if right else -1
                var y = size if top else -1
                var near_x = last if right else 0
                var near_y = last if top else 0
                var sum = (
                    self.texels[self.at(face, near_x, near_y)]
                    + self.texels[self.at(face, x, near_y)]
                    + self.texels[self.at(face, near_x, y)]
                )
                self.texels[self.at(face, x, y)] = sum / 3

    def _copy_from(
        mut self, face: Int, x: Int, y: Int, place_x: Float32, place_y: Float32
    ):
        """Fill one border texel from the face a place past the edge lands
        on."""
        var direction = self.direction(face, place_x, place_y)
        var other = cube_uv_face(direction)
        var uv = cube_uv_face_uv(direction, other)
        var last = self.size - 1
        var column = min(Int(uv.x * Float32(self.size)), last)
        var row = min(Int(uv.y * Float32(self.size)), last)
        self.texels[self.at(face, x, y)] = self.texels[
            self.at(other, column, row)
        ]


def _halved(level: _CubeLevel) -> _CubeLevel:
    """Return a level of half the size, each texel the mean of four."""
    var out = _CubeLevel(level.size // 2)
    for face in range(6):  # pragma: no branch
        for y in range(out.size):  # pragma: no branch
            for x in range(out.size):  # pragma: no branch
                var low = level.at(face, 2 * x, 2 * y)
                var high = level.at(face, 2 * x, 2 * y + 1)
                var sum = (
                    level.texels[low]
                    + level.texels[low + 1]
                    + level.texels[high]
                    + level.texels[high + 1]
                )
                out.texels[out.at(face, x, y)] = sum / 4
    out.fill_borders()
    return out^


def _seen(color: FloatColor) -> _Texel:
    """Return a color as an opaque texel."""
    return _Texel(color.r, color.g, color.b, 1)


def _cube_source(cube: CubeTexture, size: Int) -> _CubeLevel:
    """Return a cube's faces read at `size` texels a side: three.js's
    `CubemapToCubemap` shader.

    The faces are read into a level of their own size first, so that a read
    between two texels crosses the edges."""
    var faces = _CubeLevel(cube.size)
    for face in range(6):  # pragma: no branch
        for y in range(cube.size):  # pragma: no branch
            for x in range(cube.size):  # pragma: no branch
                var direction = faces.direction(
                    face, Float32(x) + 0.5, Float32(y) + 0.5
                )
                faces.texels[faces.at(face, x, y)] = _seen(
                    cube.sample(direction)
                )
    faces.fill_borders()
    if size == cube.size:
        return faces^
    var smooth = cube.faces[0].mag_filter == BILINEAR
    var out = _CubeLevel(size)
    for face in range(6):  # pragma: no branch
        for y in range(size):  # pragma: no branch
            for x in range(size):  # pragma: no branch
                var direction = out.direction(
                    face, Float32(x) + 0.5, Float32(y) + 0.5
                )
                var texel: _Texel
                if smooth:
                    texel = faces.sample(direction)
                else:
                    texel = _seen(cube.sample(direction))
                out.texels[out.at(face, x, y)] = texel
    out.fill_borders()
    return out^


def _panorama_source(image: Texture, size: Int) -> _CubeLevel:
    """Return a panorama read into six faces, each texel the mean of four
    reads: three.js's `EquirectangularToCubemap` shader."""
    var out = _CubeLevel(size)
    for face in range(6):  # pragma: no branch
        for y in range(size):  # pragma: no branch
            for x in range(size):  # pragma: no branch
                var sum = _Texel(0)
                for part in range(4):  # pragma: no branch
                    var across = Float32(0.75 if part % 2 == 1 else 0.25)
                    var up = Float32(0.75 if part > 1 else 0.25)
                    var place = equirect_uv(
                        out.direction(
                            face, Float32(x) + across, Float32(y) + up
                        )
                    )
                    sum += _seen(image.sample(place.x, place.y))
                out.texels[out.at(face, x, y)] = sum / 4
    out.fill_borders()
    return out^


struct _Planes(Movable):
    """A source's mips as one plane for each channel, so that many texels
    are read at once."""

    var red: List[Float32]
    var green: List[Float32]
    var blue: List[Float32]
    # Where each mip starts in the planes, and its size.
    var starts: List[Int32]
    var sizes: List[Int32]

    def __init__(out self, levels: List[_CubeLevel]):
        """Lay the levels one after another."""
        self.red = List[Float32]()
        self.green = List[Float32]()
        self.blue = List[Float32]()
        self.starts = List[Int32]()
        self.sizes = List[Int32]()
        for index in range(len(levels)):  # pragma: no branch
            ref texels = levels[index].texels
            self.starts.append(Int32(len(self.red)))
            self.sizes.append(Int32(levels[index].size))
            for at in range(len(texels)):  # pragma: no branch
                self.red.append(texels[at][0])
                self.green.append(texels[at][1])
                self.blue.append(texels[at][2])


@fieldwise_init
struct _Seen(ImplicitlyCopyable):
    """The light of many directions at once."""

    var red: _Lanes
    var green: _Lanes
    var blue: _Lanes

    def mixed(self, other: Self, share: _Lanes) -> Self:
        """Return this light with a share of another."""
        var kept = 1 - share
        return _Seen(
            self.red * kept + other.red * share,
            self.green * kept + other.green * share,
            self.blue * kept + other.blue * share,
        )

    def sum(self, weight: _Lanes) -> _Texel:
        """Return the weighted sum of every lane, opaque."""
        return _Texel(
            (self.red * weight).reduce_add(),
            (self.green * weight).reduce_add(),
            (self.blue * weight).reduce_add(),
            weight.reduce_add(),
        )


@fieldwise_init
struct _Looks(ImplicitlyCopyable):
    """The faces and the places on them that many directions land on:
    `cube_uv_face` and `cube_uv_face_uv`, a lane to a direction."""

    var face: _Places
    var u: _Lanes
    var v: _Lanes

    @staticmethod
    def of(x: _Lanes, y: _Lanes, z: _Lanes) -> Self:
        """Return where the directions land."""
        var ax = abs(x)
        var ay = abs(y)
        var az = abs(z)
        var on_x = ax.gt(az) & ax.gt(ay)
        var on_z = ~ax.gt(az) & az.gt(ay)
        var along = on_x.select(x, on_z.select(z, y))
        var sign = along.gt(0).select(_Lanes(1), _Lanes(-1))
        var half = 0.5 / abs(along)
        var across = on_x.select(z * sign, on_z.select(-x * sign, -x))
        var up = (on_x | on_z).select(y, -z * sign)
        var face = on_x.select(_Places(0), on_z.select(_Places(2), _Places(1)))
        return _Looks(
            face + along.gt(0).select(_Places(0), _Places(3)),
            across * half + 0.5,
            up * half + 0.5,
        )

    def read(self, source: _Planes, level: _Places) -> _Seen:
        """Return the source read at these places, each lane from its own
        level, through a bilinear filter that reaches into the border."""
        var size = _gathered_ints(source.sizes, level)
        var x = self.u * size.cast[DType.float32]() + 0.5
        var y = self.v * size.cast[DType.float32]() + 0.5
        # The border is a texel wide, so both count from zero to `size`.
        var left = x.cast[DType.int32]()
        var bottom = y.cast[DType.int32]()
        var tile = size + 2
        var at = (
            _gathered_ints(source.starts, level)
            + (self.face * tile + bottom) * tile
            + left
        )
        var across = x - left.cast[DType.float32]()
        var up = y - bottom.cast[DType.float32]()
        return _Seen(
            _bilinear(source.red, at, tile, across, up),
            _bilinear(source.green, at, tile, across, up),
            _bilinear(source.blue, at, tile, across, up),
        )


def _gathered_ints(values: List[Int32], at: _Places) -> _Places:
    """Return one of a list's values for each lane."""
    return values.unsafe_ptr().unsafe_gather(at)


def _bilinear(
    plane: List[Float32],
    at: _Places,
    tile: _Places,
    across: _Lanes,
    up: _Lanes,
) -> _Lanes:
    """Return a plane read between the four texels from `at`, a row being
    `tile` texels on."""
    var from_plane = plane.unsafe_ptr()
    var left = 1 - across
    return (
        from_plane.unsafe_gather(at) * left
        + from_plane.unsafe_gather(at + 1) * across
    ) * (1 - up) + (
        from_plane.unsafe_gather(at + tile) * left
        + from_plane.unsafe_gather(at + tile + 1) * across
    ) * up


@fieldwise_init
struct _Taps(ImplicitlyCopyable):
    """Many directions of a kernel around the z axis, and how each one is
    read."""

    var x: _Lanes
    var y: _Lanes
    var z: _Lanes
    # Each one's share of the sum, before the sum is divided by the total.
    var weight: _Lanes
    # The source's mip, and how far toward the next one.
    var level: _Places
    var blend: _Lanes

    @staticmethod
    def none() -> Self:
        """Return taps that look along the axis and weigh nothing."""
        return _Taps(
            _Lanes(0), _Lanes(0), _Lanes(1), _Lanes(0), _Places(0), _Lanes(0)
        )


struct _Kernel(Movable):
    """Every direction that a filtered texel reads."""

    var taps: List[_Taps]
    var count: Int

    def __init__(out self):
        """Create an empty kernel."""
        self.taps = List[_Taps]()
        self.count = 0

    def add(
        mut self,
        aside: Float32,
        phi: Float32,
        z: Float32,
        weight: Float32,
        lod: Float32 = 0,
    ):
        """Add one direction, `aside` from the axis at the angle `phi`,
        read `lod` mips down the source."""
        self.place(cos(phi) * aside, sin(phi) * aside, z, weight, lod)

    def place(
        mut self,
        x: Float32,
        y: Float32,
        z: Float32,
        weight: Float32,
        lod: Float32 = 0,
    ):
        """Add one direction by its three parts."""
        var lane = self.count % _LANES
        if lane == 0:
            self.taps.append(_Taps.none())
        ref taps = self.taps[len(self.taps) - 1]
        var whole = floor(lod)
        taps.x[lane] = x
        taps.y[lane] = y
        taps.z[lane] = z
        taps.weight[lane] = weight
        taps.level[lane] = Int32(whole)
        taps.blend[lane] = lod - whole
        self.count += 1


def _radical_inverse(index: Int) -> Float32:
    """Return the van der Corput radical inverse of an eight-bit index:
    three.js's `radicalInverse_VdC` for `GGX_SAMPLES` samples."""
    var bits = index
    var out = Float32(0)
    var place = Float32(0.5)
    for _ in range(8):  # pragma: no branch
        if bits % 2 == 1:
            out += place
        place /= 2
        bits //= 2
    return out


def _ggx_kernel(roughness: Float32, last: Int) -> _Kernel:
    """Return the directions a sharp copy reads, and the mip of each: the
    loop of three.js's `PMREMGGXConvolution` shader, whose terms do not
    depend on the texel.

    `last` is the source's last mip, one texel a side."""
    var alpha = roughness * roughness
    var alpha2 = alpha * alpha
    # Match the source texel's solid angle to one sample's share, with a
    # half-mip bias that reduces the noise.
    var bias = (
        Float32(last) + 0.5 * log2(6 / (Float32(GGX_SAMPLES) * alpha2)) + 0.5
    )
    var kernel = _Kernel()
    for index in range(GGX_SAMPLES):  # pragma: no branch
        var share = Float32(index) / Float32(GGX_SAMPLES)
        var inverse = 1 / (1 - share + alpha2 * share)
        var facing = (1 - share - alpha2 * share) * inverse
        # A share close to one looks below the surface. A lobe narrower
        # than one sample's share has none.
        if facing > 0:
            var lod = log2(alpha2 * inverse) + bias
            kernel.add(
                2 * alpha * sqrt(share * (1 - share)) * inverse,
                2 * Float32(pi) * _radical_inverse(index),
                facing,
                facing,
                min(max(lod, 0), Float32(last)),
            )
    return kernel^


def _blur_kernel(sigma: Float32) -> _Kernel:
    """Return the directions one pass of the first blur reads: the loop of
    three.js's `PMREMSphericalGaussianBlur` shader, a golden-angle spiral.
    """
    # The kernel ends at three standard deviations or at the antipode.
    var widest = min(3 * sigma, Float32(pi))
    var truncation = 1 - exp(-0.5 * widest * widest / (sigma * sigma))
    var kernel = _Kernel()
    for index in range(BLUR_SAMPLES):  # pragma: no branch
        var stratum = (Float32(index) + 0.5) / Float32(BLUR_SAMPLES)
        var theta = sigma * sqrt(-2 * log(1 - stratum * truncation))
        kernel.add(
            sin(theta),
            Float32(index) * GOLDEN_ANGLE,
            cos(theta),
            sin(theta) / theta,
        )
    return kernel^


__async def _gather_task(
    into: MutPointer[_CubeLevel, MutAnyOrigin],
    source: ImmPointer[_Planes, ImmAnyOrigin],
    kernel: ImmPointer[_Kernel, ImmAnyOrigin],
    face: Int,
):
    """Fill one face of a level, each texel the weighted mean of a kernel
    turned to face the texel's direction."""
    var size = into[].size
    for place in range(size * size):  # pragma: no branch
        var x = place % size
        var y = place // size
        var normal = into[].direction(face, Float32(x) + 0.5, Float32(y) + 0.5)
        var tangent = Vector3(0, 0, 1)
        if abs(normal.z) >= 0.999:
            tangent = Vector3(1, 0, 0)
        tangent.cross(normal)
        tangent.normalize()
        var bitangent = normal
        bitangent.cross(tangent)
        var sum = _Texel(0)
        for index in range(len(kernel[].taps)):  # pragma: no branch
            ref taps = kernel[].taps[index]
            var looks = _Looks.of(
                tangent.x * taps.x + bitangent.x * taps.y + normal.x * taps.z,
                tangent.y * taps.x + bitangent.y * taps.y + normal.y * taps.z,
                tangent.z * taps.x + bitangent.z * taps.y + normal.z * taps.z,
            )
            # The last mip is a texel a side, and blends with nothing. Its
            # `level + 1` is held at it.
            var next = min(
                taps.level + 1, _Places(Int32(len(source[].sizes) - 1))
            )
            sum += (
                looks.read(source[], taps.level)
                .mixed(looks.read(source[], next), taps.blend)
                .sum(taps.weight)
            )
        var at = into[].at(face, x, y)
        into[].texels[at] = sum / sum[3]


def _gathered(source: _Planes, size: Int, kernel: _Kernel) -> _CubeLevel:
    """Return a level of `size` texels a side read through a kernel, a task
    to a face."""
    var out = _CubeLevel(size)
    var group = TaskGroup()
    for face in range(6):  # pragma: no branch
        group.create_task(
            _gather_task(
                Pointer(to=out).unsafe_origin_cast[MutAnyOrigin](),
                Pointer(to=source).unsafe_origin_cast[ImmAnyOrigin](),
                Pointer(to=kernel).unsafe_origin_cast[ImmAnyOrigin](),
                face,
            )
        )
    group.wait()
    out.fill_borders()
    return out^


@fieldwise_init
struct _SourceTexels(ImplicitlyCopyable):
    """Many texels of a small source: their unit directions, their colors,
    and the part of their weight that no roughness changes."""

    var x: _Lanes
    var y: _Lanes
    var z: _Lanes
    var weight: _Lanes
    var color: _Seen


def _source_texels(source: _CubeLevel) -> List[_SourceTexels]:
    """Return every texel of a source, sixteen at a time. The source's size
    is a multiple of four, so none is left over."""
    var out = List[_SourceTexels]()
    var dark = _Seen(_Lanes(0), _Lanes(0), _Lanes(0))
    for index in range(6 * source.size * source.size):  # pragma: no branch
        var lane = index % _LANES
        if lane == 0:
            out.append(
                _SourceTexels(_Lanes(0), _Lanes(0), _Lanes(0), _Lanes(0), dark)
            )
        ref texels = out[len(out) - 1]
        var x = index % source.size
        var y = index // source.size % source.size
        var face = index // (source.size * source.size)
        var direction = source.direction(
            face, Float32(x) + 0.5, Float32(y) + 0.5
        )
        # One over the distance to the texel, on a cube whose faces are one
        # unit out.
        var near = max(
            max(abs(direction.x), abs(direction.y)), abs(direction.z)
        )
        var color = source.texels[source.at(face, x, y)]
        texels.x[lane] = direction.x
        texels.y[lane] = direction.y
        texels.z[lane] = direction.z
        texels.weight[lane] = near * near * near
        texels.color.red[lane] = color[0]
        texels.color.green[lane] = color[1]
        texels.color.blue[lane] = color[2]
    return out^


def _integrated(
    source: List[_SourceTexels], size: Int, roughness: Float32
) -> _CubeLevel:
    """Return a level of `size` texels a side, each the mean of every texel
    of a small source under the GGX lobe: three.js's `PMREMGGXIntegration`
    shader."""
    var alpha2 = roughness**4
    var out = _CubeLevel(size)
    for place in range(6 * size * size):  # pragma: no branch
        var x = place % size
        var y = place // size % size
        var face = place // (size * size)
        var normal = out.direction(face, Float32(x) + 0.5, Float32(y) + 0.5)
        var sum = _Texel(0)
        for index in range(len(source)):  # pragma: no branch
            ref texels = source[index]
            var facing = max(
                normal.x * texels.x + normal.y * texels.y + normal.z * texels.z,
                _Lanes(0),
            )
            var spread = 1 + alpha2 + (alpha2 - 1) * facing
            sum += texels.color.sum(facing * texels.weight / (spread * spread))
        out.texels[out.at(face, x, y)] = sum / sum[3]
    out.fill_borders()
    return out^


def _chain(var first: _CubeLevel) -> List[_CubeLevel]:
    """Return a level and every halving after it, down to one texel."""
    var levels = List[_CubeLevel]()
    levels.append(first^)
    while levels[len(levels) - 1].size > 1:
        var next = _halved(levels[len(levels) - 1])
        levels.append(next^)
    return levels^


def _place(mut image: Texture, level: _CubeLevel, bottom: Int):
    """Write a level's six tiles into the layout image, `bottom` rows up."""
    var tile = level.size + 2
    for face in range(6):  # pragma: no branch
        var left = (face % 3) * tile
        var low = bottom + (tile if face > 2 else 0)
        for y in range(tile):  # pragma: no branch
            var row = image.height - 1 - (low + y)
            var to = (row * image.width + left) * 4
            var at = level.at(face, -1, y - 1)
            for x in range(tile):  # pragma: no branch
                for part in range(4):  # pragma: no branch
                    image.data[to + x * 4 + part] = level.texels[at + x][part]


def _layout(var first: _CubeLevel, blur: Float32 = 0) raises -> Texture:
    """Return the PMREM image of a source: three.js's `_applyPMREM`, after
    `_blur` when `blur` is above zero."""
    var size = first.size
    var log_size = pmrem_lod_max(size, size)
    var last = log_size - CUBE_UV_LOD_MIN
    var source = _chain(first^)
    if blur > 0:
        # Two passes share the variance. No blur is wider than the sphere.
        var kernel = _blur_kernel(min(blur, Float32(pi)) / sqrt(Float32(2)))
        var once = List[_CubeLevel]()
        once.append(_gathered(_Planes(source), size, kernel))
        source = _chain(_gathered(_Planes(once), size, kernel))
    var width = cube_uv_width(log_size)
    var height = cube_uv_height(log_size)
    var data = List[Float32](length=width * height * 4, fill=0)
    var image = float_texture(
        width, height, data^, CLAMP, BILINEAR, False, IGNORED
    )
    # three.js's flat PMREM texture was `CubeUVReflectionMapping`.
    image.mapping = CUBE_UV_REFLECTION_MAPPING
    _place(image, source[0], 0)
    # At least sixteen texels a side, so a mip of the source is that size.
    var small = _source_texels(
        source[log_size - pmrem_lod_max(INTEGRATION_SIZE, 1)]
    )
    var planes = _Planes(source)
    for lod in range(1, last + 1):  # pragma: no branch
        var roughness = lod_to_roughness(lod, last)
        var bottom = height - cube_uv_height(log_size - lod)
        if lod > last - INTEGRATION_LEVELS:
            _place(image, _integrated(small, size >> lod, roughness), bottom)
        else:
            _place(
                image,
                _gathered(
                    planes, size >> lod, _ggx_kernel(roughness, log_size)
                ),
                bottom,
            )
    return image^


def _require_minimum(minimum: Int) raises:
    """Refuse a least size that leaves no copy but the sharpest.

    Raises:
        Error: If the minimum is below sixteen.
    """
    if minimum < INTEGRATION_SIZE:
        raise Error("A PMREM's least size is sixteen texels or more")


def pmrem_from_cube(
    cube: CubeTexture, minimum: Int = PMREM_MIN_SIZE
) raises -> CubeTexture:
    """Return a cube texture prefiltered for every roughness: three.js's
    `PMREMGenerator.fromCubemap`.

    The copies are sized from the faces, as three.js sizes them: the
    sharpest is the face size rounded down to a power of two, and at least
    `minimum`. A cube made from a panorama is prefiltered from the
    panorama, as `pmrem_from_equirectangular` does it.

    Args:
        cube: The environment. Byte or float faces, any color space; it is
            read in linear light through `CubeTexture.sample`.
        minimum: The least size of the sharpest copy, at least sixteen.
            three.js's is always 256, the default. A smaller one is
            faster, and its copies are for fewer roughnesses.

    Returns:
        A copy of the cube, with its PMREM in `cube_uv`.

    Raises:
        Error: If the cube is refused by `CubeTexture.validate`, or the
            minimum is below sixteen.
    """
    return pmrem_from_faces(cube, Angle(0.0, RADIAN), minimum)


def pmrem_from_faces(
    cube: CubeTexture, sigma: Angle, minimum: Int = PMREM_MIN_SIZE
) raises -> CubeTexture:
    """Return a cube texture prefiltered for every roughness, its source
    blurred first: the second half of three.js's
    `PMREMGenerator.fromScene`, after the six faces are drawn.

    `renderers.environment.pmrem_from_scene` draws the faces and calls
    this. The copies are sized from the faces, as `pmrem_from_cube` sizes
    them.

    Args:
        cube: The six drawn faces, byte or float.
        sigma: How far to blur the source, three.js's `sigma`, a standard
            deviation on the sphere. Zero blurs nothing.
        minimum: The least size of the sharpest copy, at least sixteen.

    Returns:
        A copy of the cube, with its PMREM in `cube_uv`.

    Raises:
        Error: If the cube is refused by `CubeTexture.validate`, the sigma
            is negative or not finite, or the minimum is below sixteen.
    """
    var blur = sigma.to(RADIAN)
    require_non_negative_finite(
        Float64(blur), "A PMREM blur must be a finite angle, not negative"
    )
    _require_minimum(minimum)
    cube.validate()
    var out = CubeTexture(copy=cube)
    if cube.has_panorama():
        var size = 1 << pmrem_lod_max(cube.panorama.width // 4, minimum)
        out.cube_uv = _layout(_panorama_source(cube.panorama, size), blur)
    else:
        var size = 1 << pmrem_lod_max(cube.size, minimum)
        out.cube_uv = _layout(_cube_source(cube, size), blur)
    out.validate()
    return out^


def pmrem_from_equirectangular(
    image: Texture, minimum: Int = PMREM_MIN_SIZE
) raises -> CubeTexture:
    """Return a cube texture prefiltered for every roughness from a
    panorama: three.js's `PMREMGenerator.fromEquirectangular`.

    The sharpest copy reads the panorama at `equirect_uv` of four places in
    every texel, as three.js's `EquirectangularToCubemap` shader does, so
    the panorama is resampled once and a small bright sun is not lost. The
    copies are sized from a quarter of its width, as three.js sizes them.
    The six faces are `cube_from_equirectangular` at the sharpest copy's
    size.

    Args:
        image: The panorama, byte or float.
        minimum: The least size of the sharpest copy, at least sixteen; see
            `pmrem_from_cube`.

    Returns:
        The cube texture, with its PMREM in `cube_uv`. A panorama whose
        `mapping` is equirectangular is kept in the cube too, as
        `cube_of_panorama` keeps it, so every reader but the PMREM's
        samples it directly.

    Raises:
        Error: If the panorama is blank or refused by `Texture.validate`,
            or the minimum is below sixteen.
    """
    _require_minimum(minimum)
    var size = 1 << pmrem_lod_max(image.width // 4, minimum)
    var faces = cube_from_equirectangular(image, size, False)
    faces.cube_uv = _layout(_panorama_source(image, size))
    if image.mapping.is_equirectangular():
        faces.panorama = Texture(copy=image)
        faces.mapping = image.mapping
    faces.validate()
    return faces^
