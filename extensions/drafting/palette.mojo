# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The colors of a drawing: indices from 1 to 255, and true colors.

The indices from 1 to 6 are red, yellow, green, cyan, blue and magenta.
Seven is white. Eight and nine are grays. The indices from 10 to 249 are
24 hues of ten shades. The tens give the hue, 15 degrees apart from red.
The last digit gives the shade: two for each of five brightnesses, and
the odd one is half as strong. The indices from 250 are grays.

A true color is a red, a green and a blue byte in one integer. A stroke
holds an index or a true color in one number: `TRUE_COLOR` plus the bytes
is a true color.
"""

from render.srgb import srgb_to_linear

# The least number that is a true color and not an index.
comptime TRUE_COLOR = 1 << 24


def _shares(index: Int) -> Tuple[Float32, Float32, Float32]:
    """Return a color of the palette as a screen shows it, to one."""
    if index < 1 or index > 255 or index == 7:
        return (Float32(1.0), Float32(1.0), Float32(1.0))
    if index >= 250 or index == 8 or index == 9:
        var grays: List[Int] = [51, 91, 132, 173, 214, 255]
        var level = 128 if index == 8 else 192
        if index >= 250:
            level = grays[index - 250]
        var gray = Float32(level) / 255.0
        return (gray, gray, gray)
    # The first six are the hues 60 degrees apart, at full strength.
    var hue = 4 * (index - 1)
    var bright = 255
    var weakest = Float32(0.0)
    if index >= 10:
        var levels: List[Int] = [255, 165, 127, 76, 38]
        hue = index // 10 - 1
        bright = levels[index % 10 // 2]
        weakest = 0.5 if index % 2 == 1 else 0.0
    var out = List[Float32]()
    for part in range(3):
        # How far the hue is from this primary, around the circle.
        var gap = abs(hue - 8 * part)
        gap = min(gap, 24 - gap)
        var share = min(max(Float32(8 - gap) / 4.0, 0.0), 1.0)
        share = weakest + (1.0 - weakest) * share
        out.append(share * Float32(bright) / 255.0)
    return (out[0], out[1], out[2])


def index_color(color: Int) -> Tuple[Float32, Float32, Float32]:
    """Return the linear color of the number that a stroke holds.

    Args:
        color: A color index, or `TRUE_COLOR` plus a true color.

    Returns:
        Red, green and blue, from zero to one. White for a number that is
        not one of these.
    """
    var shares = _shares(color)
    if color >= TRUE_COLOR and color < 2 * TRUE_COLOR:
        shares = (
            Float32((color >> 16) & 255) / 255.0,
            Float32((color >> 8) & 255) / 255.0,
            Float32(color & 255) / 255.0,
        )
    return (
        srgb_to_linear(shares[0]),
        srgb_to_linear(shares[1]),
        srgb_to_linear(shares[2]),
    )


def nearest_index(rgb: Int) -> Int:
    """Return the color index that is nearest to a true color.

    Args:
        rgb: The red, green and blue bytes in one integer.

    Returns:
        The index, from 1 to 255.
    """
    var red = Float32((rgb >> 16) & 255) / 255.0
    var green = Float32((rgb >> 8) & 255) / 255.0
    var blue = Float32(rgb & 255) / 255.0
    var best = 7
    var least = Float32(4.0)
    for index in range(1, 256):
        var shares = _shares(index)
        var dr = shares[0] - red
        var dg = shares[1] - green
        var db = shares[2] - blue
        var gap = dr * dr + dg * dg + db * db
        if gap < least:
            least = gap
            best = index
    return best
