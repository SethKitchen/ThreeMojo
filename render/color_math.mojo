# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Color mixes shared by the passes and the CARLA sky.

`mix_opaque` mixes red, green and blue and stays opaque.
`floor_channels` raises each negative channel to zero. `safe_half_float`
also holds each channel to the range of a half float.
`rgb_channels` returns those three channels as a vector.
"""

from math.vector3 import Vector3
from render.framebuffer import FloatColor
from std.math import max, min


def mix_opaque(a: FloatColor, b: FloatColor, t: Float32) -> FloatColor:
    """Return `a` moved toward `b` by `t`, and opaque.

    Args:
        a: The start color. Its alpha is not kept.
        b: The color to move toward.
        t: How far. Zero leaves `a`. One takes `b`'s red, green and blue.

    Returns:
        The mixed color, with alpha one.
    """
    var mixed = a.mix(b, t)
    return FloatColor(mixed.r, mixed.g, mixed.b)


def floor_channels(color: FloatColor) -> FloatColor:
    """Return `color` with each negative channel raised to zero.

    Args:
        color: The color.

    Returns:
        A color whose channels are at least zero.
    """
    return FloatColor(
        max(color.r, 0), max(color.g, 0), max(color.b, 0), max(color.a, 0)
    )


def safe_half_channel(value: Float32) -> Float32:
    """Return a channel that a half float can hold: three.js's
    `safeHalfFloat` of one number.

    Args:
        value: The channel.

    Returns:
        The channel, at most 65504. Zero for a number that is not above
        zero, and for a NaN.
    """
    if value > 0:
        return min(value, Float32(65504))
    return 0


def safe_half_float(color: FloatColor) -> FloatColor:
    """Return `color` with each channel held to a half float's range, and
    with no NaN: three.js's `safeHalfFloat`.

    Args:
        color: The color.

    Returns:
        A color whose channels are from zero through 65504.
    """
    return FloatColor(
        safe_half_channel(color.r),
        safe_half_channel(color.g),
        safe_half_channel(color.b),
        safe_half_channel(color.a),
    )


def rgb_channels(color: FloatColor) -> Vector3:
    """Return the red, green, and blue of a linear color.

    Args:
        color: The color.

    Returns:
        Its three channels. Alpha is left out.

    """
    return Vector3(color.r, color.g, color.b)
