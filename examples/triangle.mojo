# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Render one triangle and write it out.

    mojo run --num-threads 1 -I . examples/triangle.mojo [path.png]

Writes a PNG by default, since that is what image viewers and VS Code can
actually display. Pass a path ending in `.ppm` to get the human-readable text
format instead.
"""

from tools._example_output import example_destination

from core.clock import Clock
from math.vector2 import Vector2
from render.framebuffer import Color, Framebuffer
from render.png import encode as encode_png
from render.ppm import encode as encode_ppm
from render.rasterizer import Triangle, rasterize
from std.pathlib import Path
from std.sys import stderr
from units.si import MILLISECOND

comptime DEFAULT_OUTPUT = "out/triangle.png"


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))

    var background = Color(20, 24, 32)
    var foreground = Color(255, 128, 32)

    var triangle = Triangle(
        Vector2(50, 180),
        Vector2(160, 40),
        Vector2(275, 190),
    )

    var frame_clock = Clock()
    frame_clock.start()
    var target = Framebuffer(320, 240, background)
    rasterize(triangle, target, foreground)

    print(
        '{"frames_ms": ',
        frame_clock.elapsed().to(MILLISECOND),
        "}",
        sep="",
        file=stderr,
    )
    if destination.endswith(".ppm"):
        var text = String("")
        encode_ppm(target, text)
        Path(destination).write_text(text)
    else:
        Path(destination).write_bytes(encode_png(target))
    print("Wrote", destination)
