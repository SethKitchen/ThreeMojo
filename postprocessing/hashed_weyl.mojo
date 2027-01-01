# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Houston stratified noise: three.js r188's `HierarchicalHashedWeyl.js`,
from `examples/jsm/tsl/utils/`.

Each 8 by 8 tile of pixels holds each of 64 ranks once, so its numbers are
spread evenly. A hash scrambles the ranks of each tile, and moves each tile
by a phase. Each frame then moves every number by the step of a Weyl
sequence. No texture is read.

No node of r188 reads it. three.js offers it beside `bindAnalyticNoise`,
which `postprocessing.rnoise` holds.
"""

from math.vector4 import Vector4
from postprocessing.rnoise import R1_STEP, R4_STEPS


def _hashed(input: UInt32) -> UInt32:
    """Return the shader's `hashUint`."""
    var value = (input ^ (input >> 16)) * 0x21F0AAAD
    value = (value ^ (value >> 15)) * 0x735A2D97
    return value ^ (value >> 15)


def _pixel_hash(x: UInt32, y: UInt32, seed: UInt32) -> UInt32:
    """Return the shader's `pixelHash`."""
    return _hashed((x * 0x9E3779B1) ^ (y * 0x85EBCA77) ^ seed)


def hashed_weyl(
    x: Int, y: Int, index: Int, seed: Int, step: UInt32 = R1_STEP
) -> Float32:
    """Return one number of three.js's `hierarchicalHashedWeyl` at a pixel.

    Args:
        x: The column.
        y: The row.
        index: The frame or the sample. The low 32 bits count.
        seed: The seed, another one for each dimension.
        step: How far each frame moves the number, as a fraction of 2^32.

    Returns:
        A number from zero up to one.
    """
    var ux = UInt32(x & 0xFFFFFFFF)
    var uy = UInt32(y & 0xFFFFFFFF)
    var s = UInt32(seed & 0xFFFFFFFF)
    var rank = UInt32(0)
    for level in range(3):  # pragma: no branch
        var at = UInt32(level)
        var scramble = _pixel_hash(
            ux >> (at + 1), uy >> (at + 1), s ^ ((at + 1) * 0x632BE5AB)
        )
        var a = (ux >> at) & 1
        var b = (uy >> at) & 1
        var low = a if (scramble & 4) != 0 else b
        var child = ((a ^ b) << 1) | low
        rank |= (child ^ (scramble & 3)) << (30 - 2 * at)
    var phase = _pixel_hash(ux >> 3, uy >> 3, s ^ 0x02E5BE93)
    var moved = rank + phase + UInt32(index & 0xFFFFFFFF) * step
    return Float32(moved >> 8) * Float32(1.0 / 16777216.0)


def hashed_weyl4(x: Int, y: Int, index: Int, seed: Int = 0) -> Vector4:
    """Return the four numbers of three.js's `bindHierarchicalHashedWeyl`
    at a pixel.

    Args:
        x: The column.
        y: The row.
        index: The frame or the sample.
        seed: The pass's seed, so that two passes do not share a noise.

    Returns:
        Four numbers, each from zero up to one.
    """
    return Vector4(
        hashed_weyl(x, y, index, seed * 4 + 1, R4_STEPS[0]),
        hashed_weyl(x, y, index, seed * 4 + 2, R4_STEPS[1]),
        hashed_weyl(x, y, index, seed * 4 + 3, R4_STEPS[2]),
        hashed_weyl(x, y, index, seed * 4 + 4, R4_STEPS[3]),
    )
