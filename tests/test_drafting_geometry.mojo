# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The line segment geometry of a drawing's strokes."""

from core.buffer_geometry import COLOR, POSITION
from extensions.drafting.drawing import Drawing, line_entity
from extensions.drafting.geometry import (
    METER64,
    strokes_geometry,
    unit_length,
)
from extensions.drafting.ids import (
    CENTIMETER_UNIT,
    DrawingUnit,
    FOOT_UNIT,
    INCH_UNIT,
    LayerId,
    METER_UNIT,
    MILLIMETER_UNIT,
    UNITLESS,
)
from extensions.drafting.palette import index_color
from extensions.drafting.strokes import Stroke, drawing_strokes
from extensions.sdf.vector import v3
from render.srgb import srgb_to_linear
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
)
from units.si import Length64


def test_unit_length() raises:
    assert_almost_equal(unit_length(INCH_UNIT).to(METER64), 0.0254)
    assert_almost_equal(unit_length(FOOT_UNIT).to(METER64), 0.3048)
    assert_almost_equal(unit_length(MILLIMETER_UNIT).to(METER64), 0.001)
    assert_almost_equal(unit_length(CENTIMETER_UNIT).to(METER64), 0.01)
    assert_almost_equal(unit_length(METER_UNIT).to(METER64), 1.0)
    with assert_raises(contains="has no length for its unit"):
        _ = unit_length(UNITLESS)
    with assert_raises(contains="from 0 to 5"):
        _ = unit_length(DrawingUnit(6))


def _color(index: Int, red: Float32, green: Float32, blue: Float32) raises:
    var color = index_color(index)
    assert_equal(color[0], red)
    assert_equal(color[1], green)
    assert_equal(color[2], blue)


def test_index_color() raises:
    _color(1, 1.0, 0.0, 0.0)
    _color(2, 1.0, 1.0, 0.0)
    _color(3, 0.0, 1.0, 0.0)
    _color(4, 0.0, 1.0, 1.0)
    _color(5, 0.0, 0.0, 1.0)
    _color(6, 1.0, 0.0, 1.0)
    _color(7, 1.0, 1.0, 1.0)
    _color(0, 1.0, 1.0, 1.0)
    _color(256, 1.0, 1.0, 1.0)


def _bytes(index: Int, red: Int, green: Int, blue: Int) raises:
    """Check a color against the bytes that a screen shows."""
    var color = index_color(index)
    var expected: List[Int] = [red, green, blue]
    var actual: List[Float32] = [color[0], color[1], color[2]]
    for part in range(3):
        assert_almost_equal(
            actual[part],
            srgb_to_linear(Float32(expected[part]) / 255.0),
            atol=0.004,
        )


def test_palette() raises:
    _bytes(8, 128, 128, 128)
    _bytes(9, 192, 192, 192)
    _bytes(10, 255, 0, 0)
    _bytes(11, 255, 127, 127)
    _bytes(12, 165, 0, 0)
    _bytes(18, 38, 0, 0)
    _bytes(20, 255, 63, 0)
    _bytes(30, 255, 127, 0)
    _bytes(90, 0, 255, 0)
    _bytes(130, 0, 255, 255)
    _bytes(210, 255, 0, 255)
    _bytes(240, 255, 0, 63)
    _bytes(250, 51, 51, 51)
    _bytes(255, 255, 255, 255)


def test_geometry() raises:
    var drawing = Drawing()
    var walls = drawing.layer("Walls")
    drawing.layers[walls.value].color = 4
    drawing.add(line_entity(walls, v3(1.0, 2.0, 3.0), v3(4.0, 5.0, 6.0)))
    drawing.add(line_entity(LayerId(0), v3(0.0, 0.0, 0.0), v3(10.0, 0.0, 0.0)))
    var strokes = drawing_strokes(drawing, 0.1)
    var geometry = strokes_geometry(strokes, drawing, unit_length(INCH_UNIT))
    ref positions = geometry.attribute_view(String(POSITION))
    ref colors = geometry.attribute_view(String(COLOR))
    assert_equal(len(positions.data), 12)
    assert_equal(len(colors.data), 12)
    assert_almost_equal(positions.data[0], Float32(0.0254))
    assert_almost_equal(positions.data[5], Float32(0.1524))
    assert_almost_equal(positions.data[9], Float32(0.254))
    assert_equal(colors.data[0], Float32(0.0))
    assert_equal(colors.data[1], Float32(1.0))
    assert_equal(colors.data[5], Float32(1.0))
    assert_equal(colors.data[6], Float32(1.0))
    var empty = strokes_geometry(
        List[Stroke](), drawing, unit_length(METER_UNIT)
    )
    assert_equal(len(empty.attribute_view(String(POSITION)).data), 0)
    with assert_raises(contains="a length above zero"):
        _ = strokes_geometry(strokes, drawing, Length64(0.0, METER64))
    var stray: List[Stroke] = [
        Stroke(v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0), LayerId(5))
    ]
    with assert_raises(contains="names no layer"):
        _ = strokes_geometry(stray, drawing, unit_length(METER_UNIT))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
