# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The Halton low-discrepancy sequence, from three.js r188's
`examples/jsm/math/Halton.js`.

The numbers of the sequence cover zero to one evenly, however many are
taken. Two of them, in bases two and three, spread points over a square:
the jitter of temporal antialiasing, or the samples of a pixel.
"""

from core.ordinal import require_non_negative
from math.vector2 import Vector2


def halton(index: Int, base: Int) -> Float32:
    """Return an element of the Halton sequence, three.js's `halton`: the
    digits of an index in a base, mirrored around the point.

    Args:
        index: The index, from one. Zero and below give zero.
        base: The base, a prime.

    Returns:
        The element, from zero up to one.
    """
    var fraction = Float64(1)
    var result = Float64(0)
    var at = index
    while at > 0:
        fraction /= Float64(base)
        result += fraction * Float64(at % base)
        at = at // base
    return Float32(result)


def halton_sequence(
    base_x: Int, base_y: Int, length: Int
) raises -> List[Vector2]:
    """Return the first elements of a Halton sequence of two dimensions,
    three.js's `haltonSequence`.

    Args:
        base_x: The base of the first dimension, a prime.
        base_y: The base of the second dimension, another prime.
        length: How many elements.

    Returns:
        The elements, each from zero up to one in both dimensions.

    Raises:
        Error: If a base is less than two, or the length is negative.
    """
    if base_x < 2 or base_y < 2:
        raise Error("A Halton base must be two or more")
    require_non_negative(length, "A Halton sequence needs a length")
    var out = List[Vector2](capacity=length)
    for index in range(1, length + 1):
        out.append(Vector2(halton(index, base_x), halton(index, base_y)))
    return out^
