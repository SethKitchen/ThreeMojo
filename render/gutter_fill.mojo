# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Fills the texels between the charts of a baked map: three.js r188's
`examples/jsm/utils/GutterFillGenerator.js`.

A filter reads the texels on both sides of a chart's border, and a mip
level averages blocks of texels. So texels with nothing in them make dark
lines around the charts. `fill_gutters` gives each of them the color of the
charts near it.

A texel is covered when its alpha is above zero, as in the map of
`renderers.light_mapper` and of `renderers.seam_stitch`. The map is halved
down to one texel, each level averaging the covered texels. Then each
level, from the smallest, fills its holes from the level under it. A
covered texel keeps its color, and a filled one keeps an alpha of zero.
"""

from render.texture import (
    BILINEAR,
    FLOAT_TYPE,
    IGNORED,
    Texture,
    float_texture,
)
from std.math import floor


struct _Level(Copyable, Movable):
    """One size of the map: color times coverage, and coverage, one or
    zero."""

    var width: Int
    var height: Int
    var texels: List[SIMD[DType.float32, 4]]

    def __init__(out self, width: Int, height: Int):
        """Make a level with nothing in it."""
        self.width = width
        self.height = height
        self.texels = List[SIMD[DType.float32, 4]](
            length=width * height, fill=SIMD[DType.float32, 4](0)
        )

    def halved(self, width: Int, height: Int) -> _Level:
        """Return a smaller level, each texel the average of the covered
        ones it spans, two or three each way: three.js's `average`."""
        var small = _Level(width, height)
        for y in range(height):  # pragma: no branch
            var top = y * self.height // height
            var bottom = (y + 1) * self.height // height
            for x in range(width):  # pragma: no branch
                var left = x * self.width // width
                var right = (x + 1) * self.width // width
                var sum = SIMD[DType.float32, 4](0)
                for row in range(top, bottom):  # pragma: no branch
                    for column in range(left, right):  # pragma: no branch
                        sum += self.texels[row * self.width + column]
                if sum[3] > 0:
                    small.texels[y * width + x] = sum / sum[3]
        return small^

    def at(self, x: Float32, y: Float32) -> SIMD[DType.float32, 4]:
        """Return the color between four texels, with no coverage. `x` and
        `y` count texels from the first one's middle."""
        var left = floor(x)
        var top = floor(y)
        var across = x - left
        var down = y - top
        var sum = (
            self._held(Int(left), Int(top)) * (1 - across)
            + self._held(Int(left) + 1, Int(top)) * across
        ) * (1 - down) + (
            self._held(Int(left), Int(top) + 1) * (1 - across)
            + self._held(Int(left) + 1, Int(top) + 1) * across
        ) * down
        sum[3] = 0
        return sum

    def _held(self, x: Int, y: Int) -> SIMD[DType.float32, 4]:
        """Return a texel, the ones at the edges going on outside."""
        var column = min(max(x, 0), self.width - 1)
        var row = min(max(y, 0), self.height - 1)
        return self.texels[row * self.width + column]

    def fill_from(mut self, below: _Level):
        """Give each texel with no coverage the color of a smaller level."""
        var across = Float32(below.width) / Float32(self.width)
        var down = Float32(below.height) / Float32(self.height)
        for y in range(self.height):  # pragma: no branch
            for x in range(self.width):  # pragma: no branch
                var texel = y * self.width + x
                if self.texels[texel][3] == 0:
                    self.texels[texel] = below.at(
                        (Float32(x) + 0.5) * across - 0.5,
                        (Float32(y) + 0.5) * down - 0.5,
                    )


def fill_gutters(map: Texture, mipmapped: Bool = False) raises -> Texture:
    """Return a map with every texel outside of its charts filled: three.js's
    `GutterFillGenerator.generate`.

    Args:
        map: The map, a float texture. A texel with an alpha above zero is
            covered.
        mipmapped: Whether to make mip levels, which read the filled texels.

    Returns:
        A new float texture that reads the same texture coordinates. A
        covered texel is as it was. A map with no covered texel comes back
        black.

    Raises:
        Error: If the map is not a float texture.
    """
    if map.texel_type != FLOAT_TYPE:
        raise Error("A map with gutters to fill must hold floats")
    var width = map.width
    var height = map.height
    var full = _Level(width, height)
    for texel in range(width * height):  # pragma: no branch
        if map.data[texel * 4 + 3] > 0:
            full.texels[texel] = SIMD[DType.float32, 4](
                map.data[texel * 4],
                map.data[texel * 4 + 1],
                map.data[texel * 4 + 2],
                1,
            )
    # From the map down to one texel, and back.
    var levels = List[_Level]()
    levels.append(full^)
    while (
        levels[len(levels) - 1].width > 1 or levels[len(levels) - 1].height > 1
    ):
        ref above = levels[len(levels) - 1]
        var small = above.halved(
            max(above.width // 2, 1), max(above.height // 2, 1)
        )
        levels.append(small^)
    for index in reversed(range(len(levels) - 1)):
        var below = levels[index + 1].copy()
        levels[index].fill_from(below)
    var data = List[Float32](capacity=width * height * 4)
    for texel in range(width * height):  # pragma: no branch
        var value = levels[0].texels[texel]
        data.append(value[0])
        data.append(value[1])
        data.append(value[2])
        data.append(map.data[texel * 4 + 3] if value[3] > 0 else 0)
    var filled = float_texture(
        width,
        height,
        data^,
        filter=BILINEAR,
        mipmapped=mipmapped,
        alpha=IGNORED,
    )
    filled.channel = map.channel
    return filled^
