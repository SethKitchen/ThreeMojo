# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The colors of entities: their own, of their layer or of their block."""

from extensions.drafting.drawing import (
    Drawing,
    insert_entity,
    line_entity,
    parse_dxf,
    polyline_entity,
    write_dxf,
)
from extensions.drafting.ids import (
    BLOCK_COLOR,
    LAYER_COLOR,
    LayerId,
    lineweight_from_index,
    valid_lineweight,
)
from extensions.drafting.palette import TRUE_COLOR, index_color, nearest_index
from extensions.drafting.strokes import drawing_strokes
from extensions.sdf.vector import V3, v3
from std.testing import TestSuite, assert_equal, assert_raises
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _drawing() raises -> Drawing:
    """Return a block of three colors that two inserts place."""
    var out = Drawing()
    var walls = out.layer("Walls")
    out.layers[walls.value].color = 3
    var block = out.block("Part")
    var colors: List[Int] = [5, LAYER_COLOR, BLOCK_COLOR]
    for index in range(3):
        var line = line_entity(walls, v3(0, 0, 0), v3(1, 0, 0))
        line.color = colors[index]
        out.add_to_block(block, line^)
    var turn = Angle64(0, DEGREE64)
    var one = insert_entity(ZERO, block, v3(0, 0, 0), v3(1, 1, 1), turn)
    var two = insert_entity(walls, block, v3(0, 0, 0), v3(1, 1, 1), turn)
    one.color = 1
    out.add(one^)
    out.add(two^)
    var points: List[V3] = [v3(0, 0, 0), v3(1, 0, 0)]
    var bulges: List[Float64] = [0.0, 0.0]
    var path = polyline_entity(ZERO, points^, bulges^, False)
    path.color = BLOCK_COLOR
    out.add(path^)
    return out^


def _check(drawing: Drawing) raises:
    var strokes = drawing_strokes(drawing, 0.1)
    # The last is outside a block, so it has the default color.
    var expected: List[Int] = [5, 3, 1, 5, 3, 3, 7]
    assert_equal(len(strokes), len(expected))
    for index in range(len(expected)):
        assert_equal(strokes[index].color, expected[index])


def test_strokes_have_the_right_colors() raises:
    _check(_drawing())


def test_colors_go_through_a_file() raises:
    var drawing = parse_dxf(write_dxf(_drawing()))
    _check(drawing)
    assert_equal(drawing.entities[1].color, LAYER_COLOR)


def test_named_colors() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n0\nLAYER\n2\nBooks\n70\n0\n62\n31\n420\n16564615\n430\nDIC"
        " COLOR GUIDE(R)$DIC"
        " 7\n6\nContinuous\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nCIRCLE\n8\nBooks\n62\n42\n420\n14848000\n430\nRAL"
        " CLASSIC$RAL 1006\n10\n0\n20\n0\n40\n1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(drawing.layers[1].color_name, "DIC COLOR GUIDE(R)$DIC 7")
    assert_equal(drawing.layers[1].rgb, 16564615)
    assert_equal(drawing.entities[0].color_name, "RAL CLASSIC$RAL 1006")
    assert_equal(drawing.entities[0].rgb, 14848000)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.layers[1].color_name, "DIC COLOR GUIDE(R)$DIC 7")
    assert_equal(again.entities[0].color_name, "RAL CLASSIC$RAL 1006")
    assert_equal(again.entities[0].rgb, 14848000)


def test_transparency() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n440\n16777216\n"
        "10\n0\n20\n0\n11\n1\n21\n0\n0\nLINE\n8\n0\n440\n33554534\n"
        "10\n0\n20\n1\n11\n1\n21\n1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(drawing.entities[0].transparency, 16777216)
    assert_equal(drawing.entities[1].transparency, 33554534)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.entities[0].transparency, 16777216)
    assert_equal(again.entities[1].transparency, 33554534)


def test_mesh_faces_and_bad_colors() raises:
    var vertex = "0\nVERTEX\n8\n0\n70\n192\n10\n"
    var text = String(
        "0\nSECTION\n2\nENTITIES\n0\nPOLYLINE\n8\n0\n62\n4\n70\n64\n",
        vertex,
        "0\n20\n0\n",
        vertex,
        "1\n20\n0\n",
        vertex,
        "0\n20\n1\n",
        "0\nVERTEX\n8\n0\n70\n128\n71\n1\n72\n2\n73\n3\n0\nSEQEND\n",
        "0\nPOINT\n8\n0\n62\n999\n10\n0\n20\n0\n0\nENDSEC\n0\nEOF\n",
    )
    var drawing = parse_dxf(text)
    assert_equal(len(drawing.entities), 2)
    assert_equal(drawing.entities[0].color, 4)
    assert_equal(drawing.entities[1].color, LAYER_COLOR)
    var line = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    line.color = 300
    with assert_raises(contains="from 0 to 256"):
        drawing.add(line^)


def test_ids_and_palette_coverage() raises:
    assert_equal(valid_lineweight(-1), True)
    assert_equal(valid_lineweight(-2), True)
    assert_equal(valid_lineweight(-3), True)
    assert_equal(valid_lineweight(0), True)
    assert_equal(valid_lineweight(211), True)
    assert_equal(valid_lineweight(1), False)
    assert_equal(lineweight_from_index(28), -1)
    assert_equal(lineweight_from_index(29), -1)
    assert_equal(lineweight_from_index(30), -2)
    assert_equal(lineweight_from_index(31), -3)
    assert_equal(lineweight_from_index(0), 0)
    assert_equal(lineweight_from_index(23), 211)
    assert_equal(lineweight_from_index(-1), -3)
    assert_equal(lineweight_from_index(24), -3)

    _ = index_color(0)
    _ = index_color(256)
    _ = index_color(7)
    _ = index_color(250)
    _ = index_color(255)
    _ = index_color(8)
    _ = index_color(9)
    _ = index_color(1)
    _ = index_color(2)
    _ = index_color(10)
    _ = index_color(11)
    _ = index_color(TRUE_COLOR - 1)
    _ = index_color(TRUE_COLOR + 0x112233)
    _ = index_color(2 * TRUE_COLOR)
    assert_equal(nearest_index(0xFF0000), 1)
    _ = nearest_index(0x123456)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
