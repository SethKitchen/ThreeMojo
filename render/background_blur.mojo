# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A background blurred by an angular Gaussian, from three.js
`src/extras/BackgroundBlurGenerator.js`.

`Scene.background_blurriness` is a look and not a roughness. Until r187
three.js read a blurred background from its PMREM, whose copies are made
for surfaces: too few of them, and each one shaped by a GGX lobe. Since
r188 it blurs the background by itself, once for one blurriness, and reads
the result with a cubic filter.

`blur_background` does the same on the host. It gives a cube texture the
blurred image, `CubeTexture.blurred`, and the blurriness it is for. The
renderer reads that image while the scene asks for the same blurriness.
`renderers.environment.prefilter_environments` calls it for a scene, and
`loaders.object_loader` for a scene JSON document.

**The arithmetic is three.js's.** One ninth of blurriness is a standard
deviation of 0.9 degrees, and each further ninth doubles it. The image
shrinks as the blur widens, from 256 texels a side to 16, so that one
standard deviation is always 1.5 to 3 of its texels. Each texel weighs a
grid of directions in the plane that touches the sphere there. The widest
blurs weigh every direction instead.
"""

from math.finite import require_finite
from math.vector3 import Vector3
from render.cube_texture import CubeTexture
from render.cube_uv import cube_blur_height, cube_blur_width
from render.pmrem import (
    _CubeLevel,
    _Lanes,
    _Looks,
    _Places,
    _Planes,
    _SourceTexels,
    _Taps,
    _Texel,
    _Kernel,
    _chain,
    _cube_source,
    _panorama_source,
    _place,
    _source_texels,
    pmrem_lod_max,
)
from render.tasks import TaskGroup
from render.texture import BILINEAR, CLAMP, IGNORED, Texture, float_texture
from std.math import acos, atan, ceil, exp, floor, log2, max, min, sqrt

# The sizes of a blurred image, three.js's `MAX_SIZE` and its sixteen.
comptime BLUR_MAX_SIZE = 256
comptime BLUR_MIN_SIZE = 16
# The sizes a background is captured at, three.js's `MIN_SOURCE_SIZE` and
# `MAX_SOURCE_SIZE`.
comptime BLUR_MIN_SOURCE = 256
comptime BLUR_MAX_SOURCE = 512


def background_blur_sigma(blurriness: Float32) -> Float32:
    """Return how wide a blurriness is: the standard deviation of its
    Gaussian on the sphere, in radians.

    Args:
        blurriness: `Scene.background_blurriness`, zero to one.

    Returns:
        A straight line up to one ninth, then doubled at every ninth.
    """
    var ninths = blurriness * 9 - 1
    if ninths < 0:
        return max(ninths + 1, 0) / 64
    return Float32(2) ** ninths / 64


def background_blur_size(sigma: Float32) -> Int:
    """Return how many texels a side a blurred image is.

    Args:
        sigma: The blur's standard deviation in radians, above zero.

    Returns:
        A power of two from 16 to 256: the largest with a `sigma` of no
        more than three texels.
    """
    var size = BLUR_MAX_SIZE
    while size > BLUR_MIN_SIZE and Float32(size) * sigma > 6:
        size //= 2
    return size


def _touching_kernel(sigma: Float32, spacing: Float32) -> _Kernel:
    """Return a grid of taps in the plane that touches the sphere, each
    weighed by the Gaussian and by its solid angle, out to four standard
    deviations. The taps are not unit vectors: each `z` is one."""
    var radius = Int(ceil(4 * sigma / spacing))
    var falloff = -0.5 / (sigma * sigma)
    var kernel = _Kernel()
    for across in range(-radius, radius + 1):  # pragma: no branch
        var most = Int(sqrt(Float32(radius * radius - across * across) + 0.5))
        for up in range(-most, most + 1):  # pragma: no branch
            var x = Float32(across) * spacing
            var y = Float32(up) * spacing
            var squared = x * x + y * y
            var theta = atan(sqrt(squared))
            var near = 1 / sqrt(1 + squared)
            kernel.place(
                x, y, 1, exp(falloff * theta * theta) * near * near * near
            )
    return kernel^


__async def _blur_task(
    into: MutPointer[_CubeLevel, MutAnyOrigin],
    source: ImmPointer[_Planes, ImmAnyOrigin],
    kernel: ImmPointer[_Kernel, ImmAnyOrigin],
    level: Int,
    face: Int,
):
    """Fill one face of a blurred cube, each texel the weighted mean of
    the taps in its own touching plane."""
    var size = into[].size
    var coarsest = _Lanes(Float32(len(source[].sizes) - 1))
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
            var ahead_x = tangent.x * taps.x + bitangent.x * taps.y + normal.x
            var ahead_y = tangent.y * taps.x + bitangent.y * taps.y + normal.y
            var ahead_z = tangent.z * taps.x + bitangent.z * taps.y + normal.z
            # A face's texels are smaller toward its edges. A tap there
            # reads a coarser level, so that it does not skip texels.
            var reach = max(max(abs(ahead_x), abs(ahead_y)), abs(ahead_z))
            var lod = min(
                Float32(level) - 2 * log2(min(reach, _Lanes(1))), coarsest
            )
            var whole = floor(lod)
            var sharp = whole.cast[DType.int32]()
            var looks = _Looks.of(ahead_x, ahead_y, ahead_z)
            sum += (
                looks.read(source[], sharp)
                .mixed(
                    looks.read(
                        source[],
                        min(sharp + 1, coarsest.cast[DType.int32]()),
                    ),
                    lod - whole,
                )
                .sum(taps.weight)
            )
        into[].texels[into[].at(face, x, y)] = sum / sum[3]


def _narrow_blur(
    source: _Planes, level: Int, size: Int, kernel: _Kernel
) -> _CubeLevel:
    """Return a cube blurred by a kernel of taps, a task to a face."""
    var out = _CubeLevel(size)
    var group = TaskGroup()
    for face in range(6):  # pragma: no branch
        group.create_task(
            _blur_task(
                Pointer(to=out).unsafe_origin_cast[MutAnyOrigin](),
                Pointer(to=source).unsafe_origin_cast[ImmAnyOrigin](),
                Pointer(to=kernel).unsafe_origin_cast[ImmAnyOrigin](),
                level,
                face,
            )
        )
    group.wait()
    return out^


def _wide_blur(
    source: List[_SourceTexels], size: Int, sigma: Float32
) -> _CubeLevel:
    """Return a cube each of whose texels weighs every texel of a small
    source by the angle to it."""
    var falloff = -0.5 / (sigma * sigma)
    var out = _CubeLevel(size)
    for place in range(6 * size * size):  # pragma: no branch
        var x = place % size
        var y = place // size % size
        var face = place // (size * size)
        var normal = out.direction(face, Float32(x) + 0.5, Float32(y) + 0.5)
        var sum = _Texel(0)
        for index in range(len(source)):  # pragma: no branch
            ref texels = source[index]
            var facing = (
                normal.x * texels.x + normal.y * texels.y + normal.z * texels.z
            )
            var theta = acos(max(min(facing, _Lanes(1)), _Lanes(-1)))
            sum += texels.color.sum(
                exp(falloff * theta * theta) * texels.weight
            )
        out.texels[out.at(face, x, y)] = sum / sum[3]
    return out^


def blur_background(
    cube: CubeTexture, blurriness: Float32
) raises -> CubeTexture:
    """Return a cube texture that holds itself blurred for a background:
    three.js's `BackgroundBlurGenerator.fromTexture`.

    A cube made from a panorama is blurred from the panorama. A PMREM that
    the cube holds stays.

    Args:
        cube: The background, byte or float.
        blurriness: `Scene.background_blurriness`, above zero and at most
            one.

    Returns:
        A copy of the cube, with the image in `blurred` and the blurriness
        in `blurriness`.

    Raises:
        Error: If the cube is refused by `CubeTexture.validate`, or the
            blurriness is not above zero and at most one.
    """
    require_finite(Float64(blurriness), "A background blur must be finite")
    if blurriness <= 0 or blurriness > 1:
        raise Error("A background blur is above zero and at most one")
    cube.validate()
    var sigma = background_blur_sigma(blurriness)
    var size = background_blur_size(sigma)
    # The source is read at twice the image's size, and no finer than the
    # smallest capture.
    var read_size = min(2 * size, BLUR_MIN_SOURCE)
    var spacing = 2 / Float32(read_size)
    var texel = 2 / Float32(size)
    # The bilinear read of the source and the cubic read of the image blur
    # too, so their share of the variance comes off.
    var baked = max(
        sqrt(
            max(
                sigma * sigma - texel * texel / 3 - spacing * spacing / 6,
                0,
            )
        ),
        texel / 4,
    )
    var detail = cube.size
    if cube.has_panorama():
        detail = cube.panorama.width // 8
    var capture = min(
        1 << pmrem_lod_max(detail, BLUR_MIN_SOURCE), BLUR_MAX_SOURCE
    )
    var chain: List[_CubeLevel]
    if cube.has_panorama():
        chain = _chain(_panorama_source(cube.panorama, capture))
    else:
        chain = _chain(_cube_source(cube, capture))
    var level = pmrem_lod_max(capture, 1) - pmrem_lod_max(read_size, 1)
    var blurred: _CubeLevel
    if size > BLUR_MIN_SIZE:
        blurred = _narrow_blur(
            _Planes(chain), level, size, _touching_kernel(baked, spacing)
        )
    else:
        blurred = _wide_blur(_source_texels(chain[level]), size, baked)
    blurred.fill_borders()
    var width = cube_blur_width(size)
    var height = cube_blur_height(size)
    var data = List[Float32](length=width * height * 4, fill=0)
    var image = float_texture(
        width, height, data^, CLAMP, BILINEAR, False, IGNORED
    )
    _place(image, blurred, 0)
    var out = CubeTexture(copy=cube)
    out.blurred = image^
    out.blurriness = blurriness
    out.validate()
    return out^
