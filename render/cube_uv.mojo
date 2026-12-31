# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""How a prefiltered environment is laid out and read, from three.js's
`envmap_common_pars_fragment` and `PMREMGenerator`.

A PMREM holds one environment many times over, each copy filtered for one
roughness. three.js r188 keeps the copies as the mip levels of a cube
render target, and the hardware filters across the edges between faces.
Neither rasterizer here has such a sampler, so the copies are packed into
one flat image that any bilinear read can use.

Each copy is six square tiles, three across and two up. The sharpest copy
is `2^lod_max` texels a side and sits at the bottom left. Each copy above
it is half the size, down to eight texels, three.js's `LOD_MIN`. Every
tile has a border of one texel, which holds the texels of the faces next
to it. So a bilinear read near an edge mixes the two faces as the hardware
of a cube texture does. The whole image is `3 * (2^lod_max + 2)` texels
wide and as tall as the tiles are, `cube_uv_height`.

A "mip" counts from the sharpest copy, zero, to the last one, `lod_max`
less three. `roughness_to_mip` is three.js's curve from a roughness to a
mip, and `cube_uv_taps` names the two copies either side of it.

**The faces.** The six tiles are in the order and the orientation that
three.js's own flat layout used before r188. The layout is internal to a
PMREM. The directions are world directions, and each tile holds what the
environment looks like in them.
"""

from math.vector2 import Vector2
from math.vector3 import Vector3
from render.framebuffer import FloatColor
from render.texture import Texture, mix_color
from std.math import floor, max, min

# The base-two logarithm of the last copy's tile size, three.js's `LOD_MIN`.
comptime CUBE_UV_LOD_MIN = 3


def cube_uv_face(direction: Vector3) -> Int:
    """Return which face a direction lands on in the cube UV layout:
    three.js r187's `getFace`.

    Zero to five for positive x, positive y, positive z, negative x,
    negative y, negative z: three.js's PMREM order, not
    `render.cube_texture`'s. A tie is broken as three.js breaks it, by its
    strict comparisons.

    Args:
        direction: Any vector.

    Returns:
        The face, zero to five.
    """
    var ax = abs(direction.x)
    var ay = abs(direction.y)
    var az = abs(direction.z)
    if ax > az:
        if ax > ay:
            return 0 if direction.x > 0 else 3
        return 1 if direction.y > 0 else 4
    if az > ay:
        return 2 if direction.z > 0 else 5
    return 1 if direction.y > 0 else 4


def cube_uv_face_uv(direction: Vector3, face: Int) -> Vector2:
    """Return where a direction lands on one face, from zero to one:
    three.js r187's `getUV`.

    Args:
        direction: Any vector; it need not be unit length.
        face: The face `cube_uv_face` chose for it.

    Returns:
        The coordinate. The middle of the face for a direction with no
        length along the face's axis, which only the zero vector has for
        the face it is given; three.js divides by zero there.
    """
    var along: Float32
    var across: Float32
    var up: Float32
    if face == 0 or face == 3:
        along = abs(direction.x)
        across = direction.z if face == 0 else -direction.z
        up = direction.y
    elif face == 1 or face == 4:
        along = abs(direction.y)
        across = -direction.x
        up = -direction.z if face == 1 else direction.z
    else:
        along = abs(direction.z)
        across = -direction.x if face == 2 else direction.x
        up = direction.y
    if along == 0:
        return Vector2(0.5, 0.5)
    return Vector2(0.5 * (across / along + 1), 0.5 * (up / along + 1))


def cube_uv_direction(u: Float32, v: Float32, face: Int) -> Vector3:
    """Return the direction through a place on one face: three.js
    r187's `getDirection` in the PMREM vertex shader, the inverse of
    `cube_uv_face_uv`.

    Args:
        u: Across the face, zero to one; a border texel lies outside.
        v: Up the face, zero to one.
        face: Zero to five, in `cube_uv_face`'s order.

    Returns:
        The direction, one unit along the face's axis, not normalized.
    """
    var s = 2 * u - 1
    var t = 2 * v - 1
    if face == 0:
        return Vector3(1, t, s)
    if face == 1:
        return Vector3(-s, 1, -t)
    if face == 2:
        return Vector3(-s, t, 1)
    if face == 3:
        return Vector3(-1, t, -s)
    if face == 4:
        return Vector3(-s, -1, t)
    return Vector3(s, t, -1)


def roughness_to_mip(roughness: Float32, lod_max: Int) -> Float32:
    """Return the mip a roughness reads: three.js's `roughnessToMip`.

    The inverse of `render.pmrem.lod_to_roughness`, `m * r * (2 - r)` with
    `m` the last mip.

    Args:
        roughness: Held between zero and one.
        lod_max: The base-two logarithm of the sharpest copy's tile size.

    Returns:
        The mip, zero for a mirror and the last one for roughness one.
    """
    var rough = min(max(roughness, Float32(0)), Float32(1))
    return Float32(lod_max - CUBE_UV_LOD_MIN) * rough * (2 - rough)


def cube_uv_height(lod_max: Int) -> Int:
    """Return how tall a layout image is: two tiles and their borders for
    every copy, from the sharpest to the last.

    Args:
        lod_max: The base-two logarithm of the sharpest copy's tile size,
            at least three. Two gives zero, a layout with no copies.

    Returns:
        The height in texels.
    """
    return (4 << lod_max) - 16 + 4 * (lod_max - CUBE_UV_LOD_MIN + 1)


def cube_uv_width(lod_max: Int) -> Int:
    """Return how wide a layout image is: three of the sharpest copy's
    tiles and their borders.

    Args:
        lod_max: The base-two logarithm of the sharpest copy's tile size.

    Returns:
        The width in texels.
    """
    return 3 * ((1 << lod_max) + 2)


def cube_uv_lod_max(height: Int) -> Int:
    """Return the base-two logarithm of the sharpest copy's tile size from
    the layout's height, the inverse of `cube_uv_height`.

    Args:
        height: The layout image's height in texels.

    Returns:
        The logarithm, rounded down, and at least three. A height past the
        sizes an integer can name reads as sixty.
    """
    var lod = CUBE_UV_LOD_MIN
    # `4 << 61` wraps, so a larger shift is not a taller image.
    while lod < 60 and cube_uv_height(lod + 1) <= height:
        lod += 1
    return lod


def cube_uv_coordinate(
    direction: Vector3, mip: Int, lod_max: Int, width: Int, height: Int
) -> Vector2:
    """Return where one copy holds a direction, as a texture coordinate on
    the layout image.

    Args:
        direction: Any vector.
        mip: The copy, zero for the sharpest.
        lod_max: The base-two logarithm of the sharpest copy's tile size.
        width: The layout image's width in texels.
        height: The layout image's height in texels.

    Returns:
        `u` from the left and `v` from the bottom, both zero to one, as
        `Texture.sample` reads them.
    """
    var face = cube_uv_face(direction)
    var uv = cube_uv_face_uv(direction, face)
    var size = 1 << (lod_max - mip)
    var tile = size + 2
    var across = (face % 3) * tile + 1
    var up = cube_uv_height(lod_max) - cube_uv_height(lod_max - mip) + 1
    if face > 2:
        up += tile
    return Vector2(
        (Float32(across) + uv.x * Float32(size)) / Float32(width),
        (Float32(up) + uv.y * Float32(size)) / Float32(height),
    )


def cube_blur_width(size: Int) -> Int:
    """Return how wide the image of a blurred background is: three tiles
    and their borders.

    Args:
        size: The tiles' size in texels.

    Returns:
        The width in texels.
    """
    return 3 * (size + 2)


def cube_blur_height(size: Int) -> Int:
    """Return how tall the image of a blurred background is: two tiles and
    their borders.

    Args:
        size: The tiles' size in texels.

    Returns:
        The height in texels.
    """
    return 2 * (size + 2)


def _blur_read(image: Texture, face: Int, u: Float32, v: Float32) -> FloatColor:
    """Return a blurred background read at a place on the plane of a face,
    which can be past the face's edge: the direction there then lands on
    the next face."""
    var direction = cube_uv_direction(u, v, face)
    var on = cube_uv_face(direction)
    var place = cube_uv_face_uv(direction, on)
    var tile = image.height // 2
    var size = Float32(tile - 2)
    var left = Float32((on % 3) * tile + 1)
    var low = Float32((on // 3) * tile + 1)
    return image.sample(
        (left + place.x * size) / Float32(image.width),
        (low + place.y * size) / Float32(image.height),
    )


def sample_cube_blur(image: Texture, direction: Vector3) -> FloatColor:
    """Return a blurred background in a direction through a cubic filter:
    `sampleBlurred` of three.js's `backgroundCube` shader. Alpha is one.

    The four weights of a cubic B-spline fold into two bilinear reads each
    way.

    Args:
        image: `CubeTexture.blurred`.
        direction: Any vector.

    Returns:
        The light, linear.
    """
    var face = cube_uv_face(direction)
    var uv = cube_uv_face_uv(direction, face)
    var size = Float32(image.height // 2 - 2)
    var across = _spline_reads(uv.x, size)
    var up = _spline_reads(uv.y, size)
    var low = mix_color(
        _blur_read(image, face, across.near, up.near),
        _blur_read(image, face, across.far, up.near),
        across.share,
    )
    var high = mix_color(
        _blur_read(image, face, across.near, up.far),
        _blur_read(image, face, across.far, up.far),
        across.share,
    )
    var mixed = mix_color(low, high, up.share)
    return FloatColor(mixed.r, mixed.g, mixed.b, 1.0)


@fieldwise_init
struct _SplineReads(ImplicitlyCopyable):
    """Where a cubic B-spline reads one axis twice, and the second read's
    share."""

    var near: Float32
    var far: Float32
    var share: Float32


def _spline_reads(at: Float32, size: Float32) -> _SplineReads:
    """Return the two bilinear reads that make a cubic B-spline at a place
    from zero to one across `size` texels."""
    var place = at * size - 0.5
    var whole = floor(place)
    var f = place - whole
    var q = 1 - f
    var share = (1 + f * (3 + f * (3 - 2 * f))) / 6
    return _SplineReads(
        (whole + 0.5 - q * q * q / (6 * (1 - share))) / size,
        (whole + 1.5 + f * f * f / (6 * share)) / size,
        share,
    )


@fieldwise_init
struct CubeUvTaps(ImplicitlyCopyable):
    """The one or two places a PMREM is read, and how far to mix them."""

    # Where the copy at the mip rounded down holds the direction.
    var near: Vector2
    # Where the next blurrier copy holds it. Read only when `blend` is not
    # zero, because the last copy has no next one.
    var far: Vector2
    # How far from `near` toward `far`, the fraction of the mip.
    var blend: Float32


def cube_uv_taps(
    direction: Vector3, roughness: Float32, width: Int, height: Int
) -> CubeUvTaps:
    """Return where a direction is read at a roughness: a trilinear read of
    three.js's PMREM at `roughnessToMip`.

    Args:
        direction: Any vector.
        roughness: From zero to one.
        width: The layout image's width in texels.
        height: The layout image's height in texels.

    Returns:
        The two places and the mix between them.
    """
    var lod_max = cube_uv_lod_max(height)
    var mip = roughness_to_mip(roughness, lod_max)
    var whole = floor(mip)
    var level = Int(whole)
    return CubeUvTaps(
        cube_uv_coordinate(direction, level, lod_max, width, height),
        cube_uv_coordinate(direction, level + 1, lod_max, width, height),
        mip - whole,
    )


def sample_cube_uv(
    image: Texture, direction: Vector3, roughness: Float32
) -> FloatColor:
    """Return the environment a roughness sees in a direction: three.js's
    `textureLod( envMap, direction, roughnessToMip( roughness ) )`, on the
    host.

    The kernel's `_sample_cube_uv` reads the same taps from the same
    image. Alpha is one, as three.js's is.

    Args:
        image: The layout image, a PMREM's `cube_uv`.
        direction: Any vector.
        roughness: From zero to one.

    Returns:
        The light, linear.
    """
    var taps = cube_uv_taps(direction, roughness, image.width, image.height)
    var near = image.sample(taps.near.x, taps.near.y)
    if taps.blend == 0:
        return FloatColor(near.r, near.g, near.b, 1.0)
    var far = image.sample(taps.far.x, taps.far.y)
    var mixed = mix_color(near, far, taps.blend)
    return FloatColor(mixed.r, mixed.g, mixed.b, 1.0)
